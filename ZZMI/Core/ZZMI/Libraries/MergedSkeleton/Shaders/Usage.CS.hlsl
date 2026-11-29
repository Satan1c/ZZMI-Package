// marks the merged bones a replaced component's mesh uses,
// so Relate only relates the components it borrows from.
#include "Common.hlsli"

// R32_UINT: blend indices read through a float view would be denormals
Buffer<uint> blend_buffer : register(t0);

Texture1D<float4> IniParams : register(t120);

#define vertex_count	((uint)IniParams[0].x)
#define blend_stride	((uint)IniParams[0].y)
#define local_index		((uint)IniParams[0].z)

#define THREADS			256
#define WORDS			(MAX_BONES / 32)

groupshared uint g_used[WORDS];

void mark_vertex(uint vertex)
{
	uint blend = vertex * blend_stride;
	[unroll]
	for (uint influence = 0; influence < INFLUENCES; influence++)
	{
		uint bone = blend_bone(blend_buffer, blend, influence);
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

	for (uint vertex = group_index; vertex < vertex_count; vertex += THREADS)
	{
		mark_vertex(vertex);
	}

	GroupMemoryBarrierWithGroupSync();

	if (group_index < WORDS)
	{
		table[local_index].used[group_index] = g_used[group_index];
	}
}
