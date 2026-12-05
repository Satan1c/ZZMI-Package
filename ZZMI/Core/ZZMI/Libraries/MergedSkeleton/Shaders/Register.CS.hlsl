// a component's entry in its character's table: where its bones start, and how many.
#include "Common.hlsli"

Texture1D<float4> IniParams : register(t120);

#define FIRST_INDEX		((uint)IniParams[0].x)
#define BONES			((uint)IniParams[0].y)
#define LOCAL_INDEX		((uint)IniParams[0].z)

// a latched relation outlives a re-register only while the component keeps its place and size
bool identity_changed(uint size)
{
	Part part = table[LOCAL_INDEX].part;
	return part.valid != 1 || part.first != FIRST_INDEX || part.size != size;
}

// as ClearCharacter leaves them, towards and from the component; one thread registers, and Relate (the only other writer) runs in a later dispatch
void unlatch()
{
	Pairing none = (Pairing)0;
	for (uint other = 0; other < MAX_COMPONENTS; other++)
	{
		table[LOCAL_INDEX].pairs[other] = none;
		table[other].pairs[LOCAL_INDEX] = none;
	}
}

[numthreads(1, 1, 1)]
void main()
{
	uint size = min(BONES, MAX_BONES);
	if (identity_changed(size))
	{
		unlatch();
	}

	table[LOCAL_INDEX].part.first = FIRST_INDEX;
	table[LOCAL_INDEX].part.size = size;
	table[LOCAL_INDEX].part.valid = 1;
}
