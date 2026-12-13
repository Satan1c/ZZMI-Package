// at a part's first draw of the frame, when every SO pass has run:
// the transform that scales it about the character's pivot, from this draw's object->world.
// the pivot is on the floor: the reference's pelvis less its root's height.
// a part reaches the pelvis through a bone it shares with the reference, so every part finds the same point in the same frame.
#include "Common.hlsli"
#include "../../Character/Shaders/Pairs.hlsli"

// this frame's palettes: the part's, and the reference's
Buffer<float4> Bones : register(t0);
Buffer<float4> ReferenceBones : register(t1);
RWByteAddressBuffer CharacterRecords : register(u1);
RWByteAddressBuffer ComponentRecords : register(u2);

Texture1D<float4> IniParams : register(t120);

// unset: scale at most 0, offset below UNSET, hips below 0
#define SCALE_RAW		IniParams[0].x
#define OFFSET_RAW		IniParams[0].y
#define HIPS_RAW		IniParams[0].z
#define COMPONENT_ID	IniParams[0].w
#define FRAME_NUMBER	IniParams[1].x
// 1 when ReferenceBones is the reference's palette of this frame
#define REFERENCE_FRESH	IniParams[1].y

#define UNSET			-1000
// a part sharing one bone takes the pair whose relation is within this of the draw matrices'
// (metres, or any matrix entry). PICK while the reference's matrices are a frame old,
// as bones are further apart; PICK_EXACT once they are this frame's.
#define PICK			0.1
#define PICK_EXACT		0.005

// the part's bones are the source of its pairing, the reference's the target
Affine source_bone(uint bone)
{
	return load_bone(Bones, bone);
}

Affine target_bone_at(uint bone)
{
	return load_bone(ReferenceBones, bone);
}

// an affine object->world: last column (0, 0, 0, 1), not degenerate
bool is_placement(float4x4 world)
{
	bool affine = all(abs(float4(world[0].w, world[1].w, world[2].w, world[3].w - 1)) < TOLERANCE);
	return affine && abs(determinant((float3x3)world)) > TOLERANCE;
}

// this part's space into the reference's through the draw matrices: this draw's object->world, then the reference's world->object
Affine through_world_relation(float4x4 world, float4x4 reference_world)
{
	float3x3 inverse = inverse_matrix((float3x3)reference_world);
	Affine relation;
	relation.rotation = transpose(mul((float3x3)world, inverse));
	relation.translation = mul(world[3].xyz - reference_world[3].xyz, inverse);
	return relation;
}

// the one bone a part shares with the reference: the pair nearest the draw matrices' relation. all threads take part.
bool pick_single(uint group_index, bool pick, uint bones, uint reference_bones, Affine world_relation, float tolerance, out uint2 pair)
{
	uint pairs = pick ? bones * reference_bones : 0;
	float nearest_distance = tolerance;
	uint2 nearest_pair = 0;
	for (uint candidate = group_index; candidate < pairs; candidate += THREADS)
	{
		uint bone = candidate % bones;
		uint reference_bone = candidate / bones;
		float distance = difference(relation_between(bone, reference_bone), world_relation);
		if (distance < nearest_distance)
		{
			nearest_distance = distance;
			nearest_pair = uint2(bone, reference_bone);
		}
	}
	nearest(group_index, nearest_distance, nearest_pair);

	bool picked = pick && g_distance[0] < tolerance;
	pair = g_pair[0];
	GroupMemoryBarrierWithGroupSync();
	return picked;
}

// what this frame's kept pair, search or pick leaves for the next
void record(Pairing pairing, uint reference, bool single, bool keep, bool search, bool searched, bool found, uint2 pair, bool picked, uint2 picked_pair)
{
	pairing = after_search(pairing, search, searched, found, pair);
	if (!found && picked)
	{
		pairing = found_pair(pairing, picked_pair);
	}
	else if (!found && keep)
	{
		pairing = found_pair(pairing, pairing.bones);
	}

	store_pairing(ComponentRecords, COMPONENT_PAIRING, pairing);
	ComponentRecords.Store(COMPONENT_PAIRED, reference);
	ComponentRecords.Store(COMPONENT_SINGLE, found ? 0 : picked ? 1 : single);
}

// the relation to the reference from this frame's palettes:
// the kept pair while it still matches, else the pair most bones agree with, else the one bone the draw matrices point at. All threads take part.
void relate_pairs(uint group_index, bool through_world, Affine world_relation, float tolerance)
{
	// no early returns before the barriers: fxc rejects a sync after a data-dependent one
	uint reference = (uint)load_float(CharacterRecords, CHARACTER_REFERENCE);
	bool relate = reference != 0 && reference != (uint)COMPONENT_ID && REFERENCE_FRESH > 0.5;
	uint bones = relate ? palette_bones(Bones) : 0;
	uint reference_bones = relate ? palette_bones(ReferenceBones) : 0;
	load_translations(group_index, bones, reference_bones);

	// a new reference starts over
	bool paired = relate && ComponentRecords.Load(COMPONENT_PAIRED) == reference;
	Pairing pairing = (Pairing)0;
	if (paired)
	{
		pairing = load_pairing(ComponentRecords, COMPONENT_PAIRING);
	}
	bool single = paired && ComponentRecords.Load(COMPONENT_SINGLE) == 1;
	bool usable = pairing.search == SEARCH_FOUND && pairing.bones.x < bones && pairing.bones.y < reference_bones;

	// a single bone has no others to vote for it: it holds while the draw matrices agree
	bool still_holds = holds(group_index, pairing, usable && !single, bones, reference_bones);
	bool agrees = !through_world || difference(relation_between(pairing.bones.x, pairing.bones.y), world_relation) < tolerance;
	bool keep = usable && (single ? agrees : still_holds);

	uint2 pair;
	uint2 picked_pair;
	bool search = relate && !keep && may_search(pairing);
	bool found = search_pair(group_index, search, bones, reference_bones, pair);
	bool picked = pick_single(group_index, relate && !keep && !found && through_world, bones, reference_bones, world_relation, tolerance, picked_pair);

	if (group_index == 0 && relate)
	{
		record(pairing, reference, single, keep, search, bones * reference_bones > 0, found, pair, picked, picked_pair);
	}
	DeviceMemoryBarrierWithGroupSync();
}

// the part's own settings, else the character's; its own are the character's from now on
void settings(out float scale, out float offset, out float hips)
{
	bool own_scale = SCALE_RAW > 0;
	bool own_offset = OFFSET_RAW > UNSET;
	bool own_hips = HIPS_RAW >= 0;
	character_settings(load_character(CharacterRecords), scale, offset, hips);

	if (own_scale)
	{
		scale = SCALE_RAW;
		store_float(CharacterRecords, CHARACTER_SCALE, scale);
	}
	if (own_offset)
	{
		offset = OFFSET_RAW;
		store_float(CharacterRecords, CHARACTER_OFFSET, offset);
		CharacterRecords.Store(CHARACTER_OFFSET_SET, 1);
	}
	if (own_hips)
	{
		hips = HIPS_RAW;
		store_float(CharacterRecords, CHARACTER_HIPS, hips);
		CharacterRecords.Store(CHARACTER_HIPS_SET, 1);
	}
}

// the reference's origin this frame, from its last two draws when they were consecutive frames:
// a part drawn before the reference would otherwise take last frame's, off by the frame's movement
float3 expected_pelvis()
{
	float3 last = load_float3(CharacterRecords, CHARACTER_ORIGIN);
	float world_frame = load_float(CharacterRecords, CHARACTER_WORLD_FRAME);
	float previous_frame = load_float(CharacterRecords, CHARACTER_PREVIOUS_FRAME);
	bool steady = FRAME_NUMBER - world_frame == 1 && world_frame - previous_frame == 1;
	return steady ? 2 * last - load_float3(CharacterRecords, CHARACTER_PREVIOUS) : last;
}

// the reference's pelvis, its object origin, in the world
bool find_pelvis(bool valid, bool reference_drawn, float4x4 world, out float3 pelvis)
{
	bool keeper = (uint)load_float(CharacterRecords, CHARACTER_REFERENCE) == (uint)COMPONENT_ID;
	bool known = true;
	pelvis = load_float3(CharacterRecords, CHARACTER_ORIGIN);
	if (valid && keeper)
	{
		pelvis = world[3].xyz;
		float world_frame = load_float(CharacterRecords, CHARACTER_WORLD_FRAME);
		if (world_frame != FRAME_NUMBER)
		{
			store_float3(CharacterRecords, CHARACTER_PREVIOUS, load_float3(CharacterRecords, CHARACTER_ORIGIN));
			store_float(CharacterRecords, CHARACTER_PREVIOUS_FRAME, world_frame);
		}
		store_matrix(CharacterRecords, CHARACTER_WORLD, world);
		store_float(CharacterRecords, CHARACTER_WORLD_FRAME, FRAME_NUMBER);
	}
	else if (!reference_drawn)
	{
		// a reference drawn this frame put the pelvis exactly where it is; else where its last draws put it
		known = FRAME_NUMBER - load_float(CharacterRecords, CHARACTER_WORLD_FRAME) <= RECENT;
		pelvis = expected_pelvis();
	}
	return known;
}

// the floor under a pelvis origin, a root's rest height below it
float rest_floor(float3 pelvis)
{
	return dot(pelvis, WORLD_UP) - load_float(CharacterRecords, CHARACTER_ROOT_HEIGHT);
}

// at scale 1 the pivot term vanishes
bool needs_pivot(float scale, float hips)
{
	return scale != 1 || hips >= 0;
}

// the world-space shift of the part's origin: (1 - scale) * (pivot - world) + offset * up
float3 world_shift(float scale, float offset, float hips, float3 pivot, float4x4 world)
{
	float3 lift = offset * WORLD_UP;
	if (!needs_pivot(scale, hips))
	{
		return lift;
	}

	return (1 - scale) * (pivot - world[3].xyz) + lift;
}

// world' = pivot + scale * (world - pivot) + offset * up, in the part's object space
void place(bool ready, float scale, float offset, float hips, float3 pelvis, float4x4 world)
{
	float3 pivot = floor_pivot(pelvis, rest_floor(pelvis), hips);
	float3 shift = world_shift(scale, offset, hips, pivot, world);

	store_float(ComponentRecords, COMPONENT_SCALE_NOW, ready ? scale : 1);
	store_float3(ComponentRecords, COMPONENT_SHIFT, ready ? mul(shift, inverse_matrix((float3x3)world)) : 0);
	ComponentRecords.Store(COMPONENT_READY, ready ? 1 : 0);
	store_float3(ComponentRecords, COMPONENT_PIVOT, pivot);
}

[numthreads(THREADS, 1, 1)]
void main(uint group_index : SV_GroupIndex)
{
	float4x4 world = object_to_world();
	bool valid = is_placement(world);
	float world_frame = load_float(CharacterRecords, CHARACTER_WORLD_FRAME);
	bool reference_drawn = world_frame == FRAME_NUMBER;
	bool through_world = valid && load_float(CharacterRecords, CHARACTER_REFERENCE) != 0 && FRAME_NUMBER - world_frame <= RECENT;
	Affine world_relation = identity_affine();
	if (through_world)
	{
		world_relation = through_world_relation(world, load_matrix(CharacterRecords, CHARACTER_WORLD));
	}

	relate_pairs(group_index, through_world, world_relation, reference_drawn ? PICK_EXACT : PICK);
	if (group_index != 0)
	{
		return;
	}

	float3 pelvis;
	bool known = find_pelvis(valid, reference_drawn, world, pelvis);

	float scale;
	float offset;
	float hips;
	settings(scale, offset, hips);

	// without a pivot the draw matrices alone suffice
	bool applied = needs_pivot(scale, hips) ? valid && known : valid;
	place(applied, scale, offset, hips, pelvis, world);
}
