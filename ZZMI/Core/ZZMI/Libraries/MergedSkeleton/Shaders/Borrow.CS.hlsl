// writes the indirect draw args of a deferred component's re-skin:
// every vertex when its mesh uses another component's bones, none otherwise, so a component that borrows nothing costs the GPU an empty draw.
#include "Common.hlsli"

RWBuffer<uint> args_buffer : register(u0);

Texture1D<float4> IniParams : register(t120);

#define CONSUMER		((uint)IniParams[0].x)
#define VERTEX_COUNT	((uint)IniParams[0].y)

[numthreads(MAX_COMPONENTS, 1, 1)]
void main(uint group_index : SV_GroupIndex)
{
	load_table(group_index, false);
	bool borrows = borrows_any(group_index, CONSUMER);

	if (group_index == 0)
	{
		// vertex count, instance count, first vertex, first instance
		args_buffer[0] = borrows ? VERTEX_COUNT : 0;
		args_buffer[1] = 1;
		args_buffer[2] = 0;
		args_buffer[3] = 0;
	}
}
