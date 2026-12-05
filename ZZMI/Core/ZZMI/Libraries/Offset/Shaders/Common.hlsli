// Offset scales each part of a character at its first draw of the frame, in the world:
// about the floor a root's rest height below the reference's origin, with that draw's object->world.
#include "../../Character/Shaders/Bones.hlsli"
#include "../../Game/Game.hlsli"
#include "../../Character/Shaders/Pairing.hlsli"

// one per character
struct CharacterRecord
{
	// settings any part gave
	float scale;
	float offset;
	uint offset_set;
	float hips;
	uint hips_set;

	// the part with the lowest root (the pelvis): its id, read back by the ini, and that height
	float reference;
	float root_height;
	// the reference's object->world (rows 0-3, row vectors) as of its last draw, and the frame
	row_major float4x4 world;
	float world_frame;
	// the translation of the draw before it, and its frame
	float3 previous;
	float previous_frame;
};

// one per part
struct ComponentRecord
{
	// the reference its pairing is with, and whether it is the one bone the two share
	uint paired;
	uint single;
	// with the reference as the target
	Pairing pairing;

	// this frame's: p' = scale * p + shift in its object space, and whether to apply it
	float scale_now;
	float3 shift;
	uint ready;
	// the pivot it used, in the world
	float3 pivot;
};

// the settings the character's parts last gave, else none: scale 1, no offset, pivot on the floor
void character_settings(CharacterRecord c, out float scale, out float offset, out float hips)
{
	scale = c.scale > 0 ? c.scale : 1;
	offset = c.offset_set == 1 ? c.offset : 0;
	hips = c.hips_set == 1 ? c.hips : -1;
}

// the point a character scales about: on the floor under a point, or hips above it
float3 floor_pivot(float3 above, float floor, float hips)
{
	float3 under = above - dot(above, WORLD_UP) * WORLD_UP;
	return under + (floor + max(hips, 0)) * WORLD_UP;
}
