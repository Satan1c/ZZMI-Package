// marks the merged bones a replaced component's mesh uses, so Relate only relates the components it borrows from.
#include "Common.hlsli"

// R32_UINT: blend indices read through a float view would be denormals
Buffer<uint> blend_buffer : register(t0);

Texture1D<float4> IniParams : register(t120);

#define VERTEX_COUNT	((uint)IniParams[0].x)
#define BLEND_STRIDE	((uint)IniParams[0].y)
#define LOCAL_INDEX		((uint)IniParams[0].z)

#define THREADS			256
#define WORDS			(MAX_BONES / 32)

groupshared uint g_used[WORDS];

void mark_vertex(uint vertex)
{
	uint blend = vertex * BLEND_STRIDE;
	uint influences = blend_influences(BLEND_STRIDE);
	for (uint influence = 0; influence < influences; influence++)
	{
		uint bone = blend_bone(blend_buffer, blend, influences, influence);
		if (blend_weight(blend_buffer, blend, influence) > 0 && bone < MAX_BONES)
		{
			InterlockedOr(g_used[bone / 32], 1u << (bone % 32));
		}
	}
}

[numthreads(THREADS, 1, 1)]
void main(uint group_index : SV_GroupIndex)
{
	if (group_index < WORDS)
	{
		g_used[group_index] = 0;
	}

	GroupMemoryBarrierWithGroupSync();

	for (uint vertex = group_index; vertex < VERTEX_COUNT; vertex += THREADS)
	{
		mark_vertex(vertex);
	}

	GroupMemoryBarrierWithGroupSync();

	if (group_index < WORDS)
	{
		table.Store(used_address(LOCAL_INDEX, group_index), g_used[group_index]);
	}
}
