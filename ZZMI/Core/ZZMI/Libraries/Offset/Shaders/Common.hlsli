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

// the records in raw buffers, as structured ones packed them: tightly, in declaration order. each buffer holds one record, so a field's address is its offset
#define MATRIX_ROW_BYTES		16
#define MATRIX_BYTES			64

#define CHARACTER_SCALE			0
#define CHARACTER_OFFSET		4
#define CHARACTER_OFFSET_SET	8
#define CHARACTER_HIPS			12
#define CHARACTER_HIPS_SET		16
#define CHARACTER_REFERENCE		20
#define CHARACTER_ROOT_HEIGHT	24
#define CHARACTER_WORLD			28
// row 3 of the world: its translation
#define CHARACTER_ORIGIN		(CHARACTER_WORLD + 3 * MATRIX_ROW_BYTES)
#define CHARACTER_WORLD_FRAME	(CHARACTER_WORLD + MATRIX_BYTES)
#define CHARACTER_PREVIOUS		(CHARACTER_WORLD_FRAME + 4)
#define CHARACTER_PREVIOUS_FRAME	(CHARACTER_PREVIOUS + 12)
#define CHARACTER_STRIDE		(CHARACTER_PREVIOUS_FRAME + 4)

#define COMPONENT_PAIRED		0
#define COMPONENT_SINGLE		4
#define COMPONENT_PAIRING		8
#define COMPONENT_SCALE_NOW		(COMPONENT_PAIRING + PAIRING_STRIDE)
#define COMPONENT_SHIFT			(COMPONENT_SCALE_NOW + 4)
#define COMPONENT_READY			(COMPONENT_SHIFT + 12)
#define COMPONENT_PIVOT			(COMPONENT_READY + 4)
#define COMPONENT_STRIDE		(COMPONENT_PIVOT + 12)

float load_float(RWByteAddressBuffer buffer, uint address)
{
	return asfloat(buffer.Load(address));
}

void store_float(RWByteAddressBuffer buffer, uint address, float value)
{
	buffer.Store(address, asuint(value));
}

float3 load_float3(RWByteAddressBuffer buffer, uint address)
{
	return asfloat(buffer.Load3(address));
}

void store_float3(RWByteAddressBuffer buffer, uint address, float3 value)
{
	buffer.Store3(address, asuint(value));
}

float4x4 load_matrix(RWByteAddressBuffer buffer, uint address)
{
	return float4x4(
		asfloat(buffer.Load4(address)),
		asfloat(buffer.Load4(address + MATRIX_ROW_BYTES)),
		asfloat(buffer.Load4(address + 2 * MATRIX_ROW_BYTES)),
		asfloat(buffer.Load4(address + 3 * MATRIX_ROW_BYTES))
	);
}

void store_matrix(RWByteAddressBuffer buffer, uint address, float4x4 value)
{
	buffer.Store4(address, asuint(value[0]));
	buffer.Store4(address + MATRIX_ROW_BYTES, asuint(value[1]));
	buffer.Store4(address + 2 * MATRIX_ROW_BYTES, asuint(value[2]));
	buffer.Store4(address + 3 * MATRIX_ROW_BYTES, asuint(value[3]));
}

CharacterRecord load_character(RWByteAddressBuffer buffer)
{
	CharacterRecord character;
	character.scale = load_float(buffer, CHARACTER_SCALE);
	character.offset = load_float(buffer, CHARACTER_OFFSET);
	character.offset_set = buffer.Load(CHARACTER_OFFSET_SET);
	character.hips = load_float(buffer, CHARACTER_HIPS);
	character.hips_set = buffer.Load(CHARACTER_HIPS_SET);
	character.reference = load_float(buffer, CHARACTER_REFERENCE);
	character.root_height = load_float(buffer, CHARACTER_ROOT_HEIGHT);
	character.world = load_matrix(buffer, CHARACTER_WORLD);
	character.world_frame = load_float(buffer, CHARACTER_WORLD_FRAME);
	character.previous = load_float3(buffer, CHARACTER_PREVIOUS);
	character.previous_frame = load_float(buffer, CHARACTER_PREVIOUS_FRAME);
	return character;
}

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
