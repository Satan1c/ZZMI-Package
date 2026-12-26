// the relation between two components' spaces, found from a bone they share (head, spine).
// components are skinned in their own roots' spaces.
// a shared bone's two matrices give F = M_target * M_source^-1, which maps every other shared bone onto its counterpart too,
// so the pair whose F matches the most bones is kept while it still matches.
//
// needs Bones.hlsli, Game.hlsli and Pairing.hlsli.
// the includer defines source_bone and target_bone_at.

// a search runs in one group of this many threads; Place and Relate take it for their numthreads
#define THREADS			256
// bones at one spot (twist bones, copies) agree in any component, so do not vote
#define DISTINCT		0.01

Affine source_bone(uint bone);
Affine target_bone_at(uint bone);

groupshared uint	g_votes[THREADS];
groupshared float	g_distance[THREADS];
groupshared uint2	g_pair[THREADS];
// both sides' translations, read by every vote
groupshared float3	g_source[MAX_BONES];
groupshared float3	g_target[MAX_BONES];

void load_translations(uint group_index, uint bones, uint target_bones)
{
	for (uint source_index = group_index; source_index < bones; source_index += THREADS)
	{
		g_source[source_index] = source_bone(source_index).translation;
	}

	for (uint target_index = group_index; target_index < target_bones; target_index += THREADS)
	{
		g_target[target_index] = target_bone_at(target_index).translation;
	}

	GroupMemoryBarrierWithGroupSync();
}

// the relation that puts the source's bone onto the target's
Affine relation_between(uint bone, uint target_bone)
{
	Affine relation;
	relation.rotation = mul(target_bone_at(target_bone).rotation, inverse_matrix(source_bone(bone).rotation));
	relation.translation = g_target[target_bone] - mul(relation.rotation, g_source[bone]);
	return relation;
}

// source bones, away from the paired one, that the relation puts onto a target bone
uint votes_for_relation(Affine relation, uint bones, uint paired_bone, uint target_bones, uint start, uint step)
{
	float3 paired = g_source[paired_bone];
	uint votes = 0;
	for (uint source_index = start; source_index < bones; source_index += step)
	{
		float3 translation = g_source[source_index];
		if (length(translation - paired) < DISTINCT)
		{
			continue;
		}

		float3 moved = apply(relation, translation);
		// no early exit: search loops with a second exit failed on some AMD GPUs
		uint matched = 0;
		for (uint target_index = 0; target_index < target_bones; target_index++)
		{
			if (any(abs(moved - g_target[target_index]) >= TOLERANCE))
			{
				continue;
			}

			// rotations only once the translation matches
			if (difference(compose(relation, source_bone(source_index)), target_bone_at(target_index)) < TOLERANCE)
			{
				matched = 1;
			}
		}

		votes += matched;
	}

	return votes;
}

uint sum_votes(uint group_index, uint value)
{
	g_votes[group_index] = value;
	GroupMemoryBarrierWithGroupSync();
	[unroll]
	for (uint stride = THREADS / 2; stride > 0; stride >>= 1)
	{
		if (group_index < stride)
		{
			g_votes[group_index] += g_votes[group_index + stride];
		}

		GroupMemoryBarrierWithGroupSync();
	}

	uint sum = g_votes[0];
	GroupMemoryBarrierWithGroupSync();
	return sum;
}

// the pair with the most votes ends up at 0
void most_votes(uint group_index, uint votes, uint2 pair)
{
	g_votes[group_index] = votes;
	g_pair[group_index] = pair;
	GroupMemoryBarrierWithGroupSync();
	[unroll]
	for (uint stride = THREADS / 2; stride > 0; stride >>= 1)
	{
		if (group_index < stride && g_votes[group_index + stride] > g_votes[group_index])
		{
			g_votes[group_index] = g_votes[group_index + stride];
			g_pair[group_index] = g_pair[group_index + stride];
		}

		GroupMemoryBarrierWithGroupSync();
	}
}

// the pair at the least distance ends up at 0
void nearest(uint group_index, float pair_distance, uint2 pair)
{
	g_distance[group_index] = pair_distance;
	g_pair[group_index] = pair;
	GroupMemoryBarrierWithGroupSync();
	[unroll]
	for (uint stride = THREADS / 2; stride > 0; stride >>= 1)
	{
		if (group_index < stride && g_distance[group_index + stride] < g_distance[group_index])
		{
			g_distance[group_index] = g_distance[group_index + stride];
			g_pair[group_index] = g_pair[group_index + stride];
		}

		GroupMemoryBarrierWithGroupSync();
	}
}

// whether the kept pair still matches; all threads take part
bool holds(uint group_index, Pairing pairing, bool usable, uint bones, uint target_bones)
{
	uint votes = 0;
	if (usable)
	{
		votes = votes_for_relation(relation_between(pairing.bones.x, pairing.bones.y), bones, pairing.bones.x, target_bones, group_index, THREADS);
	}

	return sum_votes(group_index, votes) > 0;
}

// the pair most bones agree with, if any; all threads take part. a component's root is not always in the other's palette:
// a root on either side finds the same pairs as trying all, for a fraction of the cost.
bool search_pair(uint group_index, bool search, uint bones, uint target_bones, out uint2 pair)
{
	uint	candidates	= search ? bones * target_bones : 0;
	uint	best_votes	= 0;
	uint2	best_pair	= 0;
	for (uint candidate = group_index; candidate < candidates; candidate += THREADS)
	{
		uint bone = candidate % bones;
		uint target_bone = candidate / bones;
		if (!is_root(source_bone(bone)) && !is_root(target_bone_at(target_bone)))
		{
			continue;
		}

		uint votes = votes_for_relation(relation_between(bone, target_bone), bones, bone, target_bones, 0, 1);
		if (votes > best_votes)
		{
			best_votes = votes;
			best_pair = uint2(bone, target_bone);
		}
	}

	most_votes(group_index, best_votes, best_pair);

	bool found = search && g_votes[0] > 0;
	pair = g_pair[0];
	GroupMemoryBarrierWithGroupSync();
	return found;
}

// the relation through a pair just found or kept
Pairing found_pair(Pairing pairing, uint2 pair)
{
	pairing.search = SEARCH_FOUND;
	pairing.bones = pair;
	pairing.related = 1;
	pairing.relation = relation_between(pair.x, pair.y);
	return pairing;
}

// the pairing after this frame's search: its outcome recorded, or a frame off the wait when none ran; a found pair becomes the kept one
Pairing after_search(Pairing pairing, bool search, bool searched, bool found, uint2 pair)
{
	if (search && searched)
	{
		pairing = searched_pairing(pairing, found, pair);
	}
	else if (!search)
	{
		pairing.wait = pairing.wait - 1;
	}

	if (found)
	{
		pairing = found_pair(pairing, pair);
	}

	return pairing;
}
