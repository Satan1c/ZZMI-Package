// applies Place's transform to a copy of the part's SO output.
#include "Common.hlsli"

// the copy: position, normal, tangent per vertex
RWBuffer<float> Output : register(u0);
RWByteAddressBuffer ComponentRecords : register(u2);

Texture1D<float4> IniParams : register(t120);

#define VERTEX_COUNT	((uint)IniParams[1].z)
#define VERTEX_FLOATS	((uint)IniParams[1].w)

[numthreads(64, 1, 1)]
void main(uint3 tid : SV_DispatchThreadID)
{
	uint vertex = tid.x;
	if (vertex >= VERTEX_COUNT || ComponentRecords.Load(COMPONENT_READY) != 1)
	{
		return;
	}

	uint at = vertex * VERTEX_FLOATS + POSITION_OFFSET;
	float3 position = float3(Output[at], Output[at + 1], Output[at + 2]);
	position = load_float(ComponentRecords, COMPONENT_SCALE_NOW) * position + load_float3(ComponentRecords, COMPONENT_SHIFT);
	Output[at] = position.x;
	Output[at + 1] = position.y;
	Output[at + 2] = position.z;
}
