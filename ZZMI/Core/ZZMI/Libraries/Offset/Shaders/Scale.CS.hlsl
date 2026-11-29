// Applies Place's transform to a copy of the part's SO output,
// and gathers the lowest world height of its body for the floor.
#include "Common.hlsli"

// the copy: position, normal, tangent per vertex
RWBuffer<float> Output : register(u0);
RWStructuredBuffer<CharacterRecord> CharacterRecords : register(u1);
RWStructuredBuffer<ComponentRecord> ComponentRecords : register(u2);

Texture1D<float4> IniParams : register(t120);

#define vertex_count	((uint)IniParams[1].z)
#define vertex_floats	((uint)IniParams[1].w)

#define component_id	IniParams[0].w

#define character		CharacterRecords[0]
#define component		ComponentRecords[0]

groupshared uint g_lowest;

float world_height(float3 position)
{
	return dot(mul(float4(position, 1), object_to_world()).xyz, WORLD_UP);
}

// weapons and props share one bone at most: their low points would sink the floor
bool feeds_floor()
{
	if ((uint)character.reference == (uint)component_id)
	{
		return true;
	}

	return component.paired == (uint)character.reference && component.pairing.related == 1 && component.single == 0;
}

[numthreads(64, 1, 1)]
void main(uint3 tid : SV_DispatchThreadID, uint gi : SV_GroupIndex)
{
	if (gi == 0)
	{
		g_lowest = NO_HEIGHT;
	}
	GroupMemoryBarrierWithGroupSync();

	uint vertex = tid.x;
	if (vertex < vertex_count)
	{
		uint at = vertex * vertex_floats + POSITION_OFFSET;
		float3 position = float3(Output[at], Output[at + 1], Output[at + 2]);
		if (feeds_floor())
		{
			InterlockedMin(g_lowest, ordered(world_height(position)));
		}

		if (component.ready == 1)
		{
			position = component.scale_now * position + component.shift;
			Output[at] = position.x;
			Output[at + 1] = position.y;
			Output[at + 2] = position.z;
		}
	}
	GroupMemoryBarrierWithGroupSync();

	if (gi == 0)
	{
		InterlockedMin(character.lowest, g_lowest);
	}
}
