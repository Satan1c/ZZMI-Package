// Offset scales each part of a character at its first draw of the frame, in the world:
// about the floor under the character's lowest body mesh, with that draw's object->world.
#include "../../Character/Shaders/Bones.hlsli"
#include "../../Game/Game.hlsli"
#include "../../Character/Shaders/Pairing.hlsli"

// a float's sign; ordered heights start above every one gathered, as none is yet
#define SIGN_BIT		0x80000000
#define NO_HEIGHT		0xffffffff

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

	float floor;
	uint floor_set;
	// the lowest world height of the body meshes so far this frame (ordered), and that frame
	uint lowest;
	float lowest_frame;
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

// Floats as uints in the same order, for atomic min:
// a positive float gains the sign bit, a negative one has all its bits flipped.
uint ordered(float f)
{
	uint u = asuint(f);
	return u & SIGN_BIT ? ~u : u | SIGN_BIT;
}

float from_ordered(uint u)
{
	return asfloat(u & SIGN_BIT ? u & ~SIGN_BIT : ~u);
}

// the point a character scales about: on the floor under a point, or hips above it
float3 floor_pivot(float3 above, float floor, float hips)
{
	float3 under = above - dot(above, WORLD_UP) * WORLD_UP;
	return under + (floor + max(hips, 0)) * WORLD_UP;
}
