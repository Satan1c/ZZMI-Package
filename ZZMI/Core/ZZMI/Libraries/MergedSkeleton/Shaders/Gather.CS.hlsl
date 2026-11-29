// copies a component's palette into its character's store at its merged indices.
// it owns the indices up to the next component's first, as far as its palette goes,
// so a larger palette never overwrites a neighbour.
// the first copy in a frame keeps the previous pose.
#include "Common.hlsli"

Buffer<float4>					posed	: register(t0);
RWStructuredBuffer<StoredBone>	store	: register(u0);

Texture1D<float4> IniParams : register(t120);

#define local_index		((uint)IniParams[0].x)
#define frame_number	IniParams[0].y
#define first_copy		IniParams[0].z

uint owned_bones(Part part)
{
	uint next = MAX_BONES;
	for (uint component = 0; component < MAX_COMPONENTS; component++)
	{
		if (component != local_index && g_parts[component].valid == 1 && g_parts[component].first > part.first)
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

	Part	part	= g_parts[local_index];
	uint	count	= owned_bones(part);
	uint	bone	= tid.x;
	if (bone == 0)
	{
		table[local_index].part.count = count;
		table[local_index].part.frame = frame_number;
	}

	if (bone >= count)
	{
		return;
	}

	uint merged = part.first + bone;
	if (first_copy)
	{
		store[merged].previous = store[merged].posed;
	}

	store[merged].posed = load_bone(posed, bone);
}
