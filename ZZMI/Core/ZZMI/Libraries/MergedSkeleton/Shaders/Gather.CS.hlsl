// copies a component's palette into its character's store at its merged indices.
// it owns the indices up to the next component's first, as far as its palette goes, so a larger palette never overwrites a neighbour.
// the first copy in a frame keeps the previous pose.
#include "Common.hlsli"

Buffer<float4>					posed	: register(t0);
RWByteAddressBuffer				store	: register(u0);

Texture1D<float4> IniParams : register(t120);

#define LOCAL_INDEX		((uint)IniParams[0].x)
#define FRAME_NUMBER	IniParams[0].y
#define FIRST_COPY		IniParams[0].z

uint owned_bones(Part part)
{
	uint next = MAX_BONES;
	for (uint component = 0; component < MAX_COMPONENTS; component++)
	{
		if (component != LOCAL_INDEX && g_parts[component].valid == 1 && g_parts[component].first > part.first)
		{
			next = min(next, g_parts[component].first);
		}
	}

	return min(part.size, next - part.first);
}

[numthreads(64, 1, 1)]
void main(uint3 tid : SV_DispatchThreadID, uint group_index : SV_GroupIndex)
{
	load_table(group_index, false);

	Part	part	= g_parts[LOCAL_INDEX];
	uint	count	= owned_bones(part);
	uint	bone	= tid.x;
	if (bone == 0)
	{
		table.Store(part_address(LOCAL_INDEX, PART_COUNT), count);
		table.Store(part_address(LOCAL_INDEX, PART_FRAME), asuint(FRAME_NUMBER));
	}

	if (bone >= count)
	{
		return;
	}

	uint address = stored_address(part.first + bone);
	if (FIRST_COPY)
	{
		store_affine(store, address + STORED_PREVIOUS, load_affine(store, address + STORED_POSED));
	}

	store_affine(store, address + STORED_POSED, load_bone(posed, bone));
}
