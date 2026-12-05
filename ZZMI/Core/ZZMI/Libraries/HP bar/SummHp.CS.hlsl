#include "Common.hlsli"

RWStructuredBuffer<stored> u0 : register(u0);

Buffer<float> vb0 : register(t0);
cbuffer cb1 : register(b1)
{
	float4 cb1[29];
}

Texture1D<float4> IniParams : register(t120);


#define first_vertex	IniParams[1].x
#define total_raw		IniParams[1].y
#define stride			IniParams[1].z


[numthreads(1, 1, 1)]
void main()
{
	stored data = u0[0];

	uint counter = data.acc.counter;
	if (counter >= 3)
		return;

	uint total = (uint)total_raw;

	uint index = first_vertex * stride / 4;
	int positionX = vb0[index];
	uint value = (cb1[12].y + cb1[12].z) * 100.0 + 0.5;

	insert_sorted(data, counter, value, positionX);
	uint3 hp = data.value;

	counter++;
	data.acc.counter = counter;

	if (counter == total)
	{
		uint packed = hp.x << 14;

		if (total > 1)
		{
			packed |= hp.y << 7;

			if (total > 2)
				packed |= hp.z;
			else
				packed |= 100u;
		}
		else
			packed |= 12900u;

		data.acc.summ = packed;
	}

	u0[0] = data;
}
