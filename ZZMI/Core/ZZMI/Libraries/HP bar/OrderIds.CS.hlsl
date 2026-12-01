#include "Common.hlsli"

RWStructuredBuffer<stored> u0 : register(u0);
Buffer<float> vb0 : register(t0);

Texture1D<float4> IniParams : register(t120);

#define first_vertex	IniParams[1].x
#define total_raw		IniParams[1].y
#define value_raw		IniParams[1].z
#define stride			IniParams[1].w

[numthreads(1, 1, 1)]
void main()
{
	stored data = u0[1];

	uint counter = data.acc.counter;
	if (counter >= 3)
		return;

	uint total = (uint)total_raw;

	uint index = first_vertex * stride / 4;
	int positionX = vb0[index];
	uint value = (uint)value_raw;

	insert_sorted(data, counter, value, positionX);
	uint3 id = data.value;

	counter++;
	data.acc.counter = counter;

	if (counter == total)
	{
		uint packed = id.x << 16;

		if (total > 1)
			packed |= id.y << 8;

		if (total > 2)
			packed |= id.z;

		data.acc.summ = packed;
	}

	u0[1] = data;
}
