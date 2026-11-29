// Elects the character's reference, the part with the lowest root:
// the pelvis, or the part holding it, swings least and links the others.
#include "Common.hlsli"

Buffer<float4> Bones : register(t0);
RWStructuredBuffer<CharacterRecord> CharacterRecords : register(u1);

Texture1D<float4> IniParams : register(t120);

#define component_id	IniParams[0].x
// 1 when the character's reference is no longer skinned
#define reference_gone	IniParams[0].y

#define character		CharacterRecords[0]

[numthreads(1, 1, 1)]
void main()
{
	if (reference_gone > 0.5)
	{
		character.reference = 0;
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
		bool lower = rest_height(root) < character.root_height - TOLERANCE;
		if (character.reference == 0 || character.reference == component_id || lower)
		{
			character.reference = component_id;
			character.root_height = rest_height(root);
		}
		break;
	}
}
