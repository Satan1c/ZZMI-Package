// a component's entry in its character's table: where its bones start, and how many.
#include "Common.hlsli"

Texture1D<float4> IniParams : register(t120);

#define first_index		((uint)IniParams[0].x)
#define bones			((uint)IniParams[0].y)
#define local_index		((uint)IniParams[0].z)

[numthreads(1, 1, 1)]
void main()
{
	table[local_index].part.first = first_index;
	table[local_index].part.size = min(bones, MAX_BONES);
	table[local_index].part.valid = 1;
}
