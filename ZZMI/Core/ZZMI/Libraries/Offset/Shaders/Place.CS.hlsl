// At a part's first draw of the frame, when every SO pass has run:
// the transform that scales it about the character's pivot, from this draw's object->world.
// The pivot is on the floor: the lowest point of the character's body last frame,
// else the reference's pelvis less its root's height.
// A part reaches the pelvis through a bone it shares with the reference,
// so every part finds the same point in the same frame.
#include "Common.hlsli"
#include "../../Character/Shaders/Pairs.hlsli"

// this frame's palettes: the part's, and the reference's
Buffer<float4> Bones : register(t0);
Buffer<float4> ReferenceBones : register(t1);
RWStructuredBuffer<CharacterRecord> CharacterRecords : register(u1);
RWStructuredBuffer<ComponentRecord> ComponentRecords : register(u2);

Texture1D<float4> IniParams : register(t120);

// unset: scale at most 0, offset below UNSET, hips below 0
#define scale_raw		IniParams[0].x
#define offset_raw		IniParams[0].y
#define hips_raw		IniParams[0].z
#define component_id	IniParams[0].w
#define frame_number	IniParams[1].x
// 1 when ReferenceBones is the reference's palette of this frame
#define reference_fresh	IniParams[1].y

#define character		CharacterRecords[0]
#define component		ComponentRecords[0]

#define UNSET			-1000
// A part sharing one bone takes the pair whose relation is within this of the draw matrices'
// (metres, or any matrix entry). PICK while the reference's matrices are a frame old,
// as bones are further apart; PICK_EXACT once they are this frame's.
#define PICK			0.1
#define PICK_EXACT		0.005
// rising slowly keeps a mid-stride lift from shifting a scaled character; drops are taken at once
#define FLOOR_RISE		0.1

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
bool is_placement(float4x4 m)
{
	bool affine = all(abs(float4(m[0].w, m[1].w, m[2].w, m[3].w - 1)) < TOLERANCE);
	return affine && abs(determinant((float3x3)m)) > TOLERANCE;
}

// this part's space into the reference's through the draw matrices:
// this draw's object->world, then the reference's world->object
Affine through_world_relation(float4x4 world, float4x4 reference_world)
{
	float3x3 inverse = inverse_matrix((float3x3)reference_world);
	Affine a;
	a.rotation = transpose(mul((float3x3)world, inverse));
	a.translation = mul(world[3].xyz - reference_world[3].xyz, inverse);
	return a;
}

// The one bone a part shares with the reference: the pair nearest the draw matrices' relation.
// All threads take part.
bool pick_single(uint gi, bool pick, uint bones, uint reference_bones, Affine world_relation, float tolerance, out uint2 pair)
{
	uint pairs = pick ? bones * reference_bones : 0;
	float nearest_distance = tolerance;
	uint2 nearest_pair = 0;
	for (uint c = gi; c < pairs; c += THREADS)
	{
		uint bone = c % bones, reference_bone = c / bones;
		float distance = difference(relation_between(bone, reference_bone), world_relation);
		if (distance < nearest_distance)
		{
			nearest_distance = distance;
			nearest_pair = uint2(bone, reference_bone);
		}
	}
	nearest(gi, nearest_distance, nearest_pair);

	bool picked = pick && g_distance[0] < tolerance;
	pair = g_pair[0];
	GroupMemoryBarrierWithGroupSync();
	return picked;
}

struct Outcome
{
	bool	keep;
	bool	search;
	bool	searched;
	bool	found;
	uint2	pair;
	bool	picked;
	uint2	picked_pair;
};

// what this frame's kept pair, search or pick leaves for the next
void record(Pairing p, uint reference, bool single, Outcome o)
{
	if (o.search && o.searched)
	{
		p = searched_pairing(p, o.found, o.pair);
	}
	else if (!o.search)
	{
		p.wait = p.wait - 1;
	}

	if (o.found || o.picked)
	{
		p = found_pair(p, o.found ? o.pair : o.picked_pair);
	}
	else if (o.keep)
	{
		p = found_pair(p, p.bones);
	}

	component.pairing = p;
	component.paired = reference;
	component.single = o.found ? 0 : o.picked ? 1 : single;
}

// The relation to the reference from this frame's palettes:
// the kept pair while it still matches, else the pair most bones agree with,
// else the one bone the draw matrices point at. All threads take part.
void relate_pairs(uint gi, bool through_world, Affine world_relation, float tolerance)
{
	// no early returns before the barriers: fxc rejects a sync after a data-dependent one
	uint reference = (uint)character.reference;
	bool relate = reference != 0 && reference != (uint)component_id && reference_fresh > 0.5;
	uint bones = relate ? palette_bones(Bones) : 0, reference_bones = relate ? palette_bones(ReferenceBones) : 0;
	load_translations(gi, bones, reference_bones);

	// a new reference starts over
	bool paired = relate && component.paired == reference;
	Pairing p = (Pairing)0;
	if (paired)
	{
		p = component.pairing;
	}
	bool single = paired && component.single == 1;
	bool usable = p.search == SEARCH_FOUND && p.bones.x < bones && p.bones.y < reference_bones;

	// a single bone has no others to vote for it: it holds while the draw matrices agree
	bool still_holds = holds(gi, p, usable && !single, bones, reference_bones);
	bool agrees = !through_world || difference(relation_between(p.bones.x, p.bones.y), world_relation) < tolerance;
	bool keep = usable && (single ? agrees : still_holds);

	uint2 pair, picked_pair;
	bool search = relate && !keep && may_search(p);
	bool found = search_pair(gi, search, bones, reference_bones, pair);
	bool picked = pick_single(gi, relate && !keep && !found && through_world, bones, reference_bones, world_relation, tolerance, picked_pair);

	if (gi == 0 && relate)
	{
		Outcome outcome = { keep, search, bones * reference_bones > 0, found, pair, picked, picked_pair };
		record(p, reference, single, outcome);
	}
	DeviceMemoryBarrierWithGroupSync();
}

// the part's own settings, else the character's; its own are the character's from now on
void settings(out float scale, out float offset, out float hips)
{
	bool own_scale = scale_raw > 0, own_offset = offset_raw > UNSET, own_hips = hips_raw >= 0;
	character_settings(character, scale, offset, hips);

	if (own_scale)
	{
		scale = scale_raw;
		character.scale = scale;
	}
	if (own_offset)
	{
		offset = offset_raw;
		character.offset = offset;
		character.offset_set = 1;
	}
	if (own_hips)
	{
		hips = hips_raw;
		character.hips = hips;
		character.hips_set = 1;
	}
}

// the reference's pelvis, its object origin, in the world
bool find_pelvis(bool valid, bool reference_drawn, float4x4 world, out float3 pelvis)
{
	bool keeper = (uint)character.reference == (uint)component_id;
	bool known = true;
	pelvis = character.world[3].xyz;
	if (valid && keeper)
	{
		pelvis = world[3].xyz;
		character.world = world;
		character.world_frame = frame_number;
	}
	else if (!reference_drawn)
	{
		// a reference drawn this frame put the pelvis exactly where it is,
		// so only otherwise is it where the reference's last draw put it
		known = frame_number - character.world_frame <= RECENT;
	}
	return known;
}

// the floor follows the lowest point of last frame's body meshes, once all are in:
// it drops to it at once, so she never sinks, and rises toward it by FLOOR_RISE per frame.
// With none gathered it holds;
// before the first, the pelvis origin sits a root's rest height above the floor.
void take_floor(float3 pelvis)
{
	if (character.lowest_frame == frame_number)
	{
		return;
	}

	bool measured = character.lowest_frame > 0 && character.lowest != NO_HEIGHT;
	float lowest = from_ordered(character.lowest);

	if (character.floor_set == 0)
	{
		character.floor = measured ? lowest : dot(pelvis, WORLD_UP) - character.root_height;
		character.floor_set = 1;
	}
	else if (measured)
	{
		character.floor += (lowest < character.floor) ? lowest - character.floor : (lowest - character.floor) * FLOOR_RISE;
	}

	character.lowest = NO_HEIGHT;
	character.lowest_frame = frame_number;
}

// world' = pivot + scale * (world - pivot) + offset * up, in the part's object space
void place(bool ready, float3 pelvis, float4x4 world)
{
	float scale, offset, hips;
	settings(scale, offset, hips);
	float3 pivot = floor_pivot(pelvis, character.floor, hips);
	float3 world_shift = (1 - scale) * (pivot - world[3].xyz) + offset * WORLD_UP;

	component.scale_now = ready ? scale : 1;
	component.shift = ready ? mul(world_shift, inverse_matrix((float3x3)world)) : 0;
	component.ready = ready ? 1 : 0;
	component.pivot = pivot;
}

[numthreads(THREADS, 1, 1)]
void main(uint gi : SV_GroupIndex)
{
	float4x4 world = object_to_world();
	bool valid = is_placement(world);
	bool reference_drawn = character.world_frame == frame_number;
	bool through_world = valid && character.reference != 0 && frame_number - character.world_frame <= RECENT;
	Affine world_relation = identity_affine();
	if (through_world)
	{
		world_relation = through_world_relation(world, character.world);
	}

	relate_pairs(gi, through_world, world_relation, reference_drawn ? PICK_EXACT : PICK);
	if (gi != 0)
	{
		return;
	}

	float3 pelvis;
	bool known = find_pelvis(valid, reference_drawn, world, pelvis);
	if (known)
	{
		take_floor(pelvis);
	}
	place(valid && known && character.floor_set == 1, pelvis, world);
}
