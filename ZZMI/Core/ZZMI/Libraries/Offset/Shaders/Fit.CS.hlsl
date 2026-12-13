// elects the character's reference, the part with the lowest root: the pelvis, or the part holding it, swings least and links the others.
#include "Common.hlsli"

Buffer<float4> Bones : register(t0);
RWByteAddressBuffer CharacterRecords : register(u1);

Texture1D<float4> IniParams : register(t120);

#define COMPONENT_ID	IniParams[0].x
// 1 when the character's reference is no longer skinned
#define REFERENCE_GONE	IniParams[0].y

[numthreads(1, 1, 1)]
void main()
{
	if (REFERENCE_GONE > 0.5)
	{
		store_float(CharacterRecords, CHARACTER_REFERENCE, 0);
	}

	uint bones = palette_bones(Bones);
	for (uint b = 0; b < bones; b++)
	{
		Affine root = load_bone(Bones, b);
		if (!is_root(root))
		{
			continue;
		}

		// roots within TOLERANCE are one height: the current reference stays
		float reference = load_float(CharacterRecords, CHARACTER_REFERENCE);
		bool lower = rest_height(root) < load_float(CharacterRecords, CHARACTER_ROOT_HEIGHT) - TOLERANCE;
		if (reference == 0 || reference == COMPONENT_ID || lower)
		{
			store_float(CharacterRecords, CHARACTER_REFERENCE, COMPONENT_ID);
			store_float(CharacterRecords, CHARACTER_ROOT_HEIGHT, rest_height(root));
		}
		break;
	}
}
