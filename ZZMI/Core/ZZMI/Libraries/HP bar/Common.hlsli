// the HP bar accumulator buffer layout and the position-ordered insert shared by OrderIds and SummHp.
#ifndef HPBAR_COMMON_HLSLI
#define HPBAR_COMMON_HLSLI

struct accumulator
{
	uint counter;
	float summ;
};
struct stored
{
	uint3 value;
	int3  pos;
	accumulator acc;
};

// keeps the three slots ordered by position: slot `counter` takes the new entry, then bubbles down
void insert_sorted(inout stored data, uint counter, uint value, int positionX)
{
	uint3 v = data.value;
	int3  pos = data.pos;

	if (counter == 0)
	{
		v.x = value;
		pos.x = positionX;
	}
	else if (counter == 1)
	{
		v.y = value;
		pos.y = positionX;

		if (positionX < pos.x)
		{
			uint tv = v.x;
			v.x = v.y;
			v.y = tv;

			int  tpos = pos.x;
			pos.x = pos.y;
			pos.y = tpos;
		}
	}
	else
	{
		v.z = value;
		pos.z = positionX;

		if (positionX < pos.y)
		{
			uint tv = v.y;
			v.y = v.z;
			v.z = tv;

			int  tpos = pos.y;
			pos.y = pos.z;
			pos.z = tpos;

			if (positionX < pos.x)
			{
				tv = v.x;
				v.x = v.y;
				v.y = tv;

				tpos = pos.x;
				pos.x = pos.y;
				pos.y = tpos;
			}
		}
	}

	data.value = v;
	data.pos = pos;
}

#endif
