// builds the consumer's merged palette:
// each merged index holds its owner's bone, as the game posed it, in the consumer's space, or zero where no relation is known.
// a component not skinned lately (another outfit's) lends nothing.
#include "Common.hlsli"

ByteAddressBuffer				store			: register(t0);
RWBuffer<float4>				palette_buffer	: register(u0);

Texture1D<float4> IniParams : register(t120);

#define CONSUMER		((uint)IniParams[0].x)
#define FRAME_NUMBER	IniParams[0].z

uint owner_component(uint merged)
{
	uint owner = MAX_COMPONENTS;
	for (uint component = 0; component < MAX_COMPONENTS; component++)
	{
		Part part = g_parts[component];
		if (part.valid == 1 && merged >= part.first && merged < part.first + part.count)
		{
			owner = component;
		}
	}

	return owner;
}

// how the owner's bone reaches the consumer, if it does
uint owner_path(uint owner, uint anchor)
{
	if (owner == CONSUMER)
	{
		return PATH_SELF;
	}

	if (owner < MAX_COMPONENTS && FRAME_NUMBER - g_parts[owner].frame <= RECENT)
	{
		return path_kind(owner, anchor);
	}

	return PATH_NONE;
}

[numthreads(64, 1, 1)]
void main(uint3 tid : SV_DispatchThreadID, uint group_index : SV_GroupIndex)
{
	load_table(group_index, true);

	uint merged = tid.x;
	if (merged >= MAX_BONES)
	{
		return;
	}

	uint	owner	= owner_component(merged);
	uint	anchor	= anchor_index();
	uint	path	= owner_path(owner, anchor);
	if (path == PATH_NONE)
	{
		store_bone(palette_buffer, merged, (Affine)0);
		return;
	}

	Affine bone = load_affine(store, stored_address(merged) + STORED_POSED);
	if (owner != CONSUMER)
	{
		bone = compose(related_space(owner, anchor, path), bone);
	}

	store_bone(palette_buffer, merged, bone);
}
