// a character's components, by local index: their bones at merged indices in one store,
// and how each relates to the consumer being merged.
#include "../../Character/Shaders/Bones.hlsli"
#include "../../Game/Game.hlsli"
#include "../../Character/Shaders/Pairing.hlsli"

// $max_components in MergedSkeleton.ini
#define MAX_COMPONENTS	16

// a merged bone, as of its component's last SO pass
struct StoredBone
{
	// as the game posed it, and as posed in the pass before
	Affine	posed;
	Affine	previous;
};

// how a component reached the consumer; an external reader depends on these values
#define PATH_NONE		0
// through shared bones this pass, or the last relation found that way
#define PATH_SHARED		2
#define PATH_EARLIER	3
// through the anchor's relation
#define PATH_ANCHOR		4
// the consumer itself (Trace)
#define PATH_SELF		5

struct Part
{
	// merged index of its first bone, bones it owns (up to the next component's first),
	// and bones its palette holds (up to $count)
	uint	first;
	uint	count;
	uint	size;
	uint	valid;
	// PATH_NONE, PATH_SHARED or PATH_EARLIER: its relation to the consumer, to the anchor
	uint	related;
	uint	anchored;
	// of its last SO pass
	float	frame;
};

struct Entry
{
	Part	part;
	// towards each target (the consumer, or the anchor), by its local index
	Pairing	pairs[MAX_COMPONENTS];
	// merged bones a replaced component's mesh uses, a bit each
	uint	used[MAX_BONES / 32];
	// its space into the last consumer's, and into the anchor's
	Affine	to_consumer;
	Affine	to_anchor;
};

RWStructuredBuffer<Entry> table : register(u1);

// loaded once per group
groupshared Part	g_parts[MAX_COMPONENTS];
groupshared Affine	g_to_consumer[MAX_COMPONENTS];
groupshared Affine	g_to_anchor[MAX_COMPONENTS];

// needs at least MAX_COMPONENTS threads
void load_table(uint group_index, bool relations)
{
	if (group_index < MAX_COMPONENTS)
	{
		g_parts[group_index] = table[group_index].part;
		if (relations)
		{
			g_to_consumer[group_index] = table[group_index].to_consumer;
			g_to_anchor[group_index] = table[group_index].to_anchor;
		}
	}

	GroupMemoryBarrierWithGroupSync();
}

// the component with the most bones shares some with every other (spine, pelvis, head),
// so it links components that share at most one.
uint anchor_index()
{
	uint anchor = 0;
	uint most = 0;
	for (uint component = 0; component < MAX_COMPONENTS; component++)
	{
		if (g_parts[component].valid == 1 && g_parts[component].count > most)
		{
			anchor = component;
			most = g_parts[component].count;
		}
	}

	return anchor;
}

// whether the consumer's mesh uses any of the component's bones, a word of them at a time
bool uses(uint consumer, uint component)
{
	uint bone = g_parts[component].first;
	uint end = bone + g_parts[component].count;
	while (bone < end)
	{
		uint bits = min(32 - bone % 32, end - bone);
		uint mask = bits == 32 ? 0xffffffff : (1u << bits) - 1;
		if ((table[consumer].used[bone / 32] >> (bone % 32)) & mask)
		{
			return true;
		}

		bone += bits;
	}

	return false;
}

// fresh beats earlier, then direct beats through the anchor
uint path_kind(uint component, uint anchor)
{
	uint	related	= g_parts[component].related;
	uint	via		= g_parts[component].anchored;
	uint	onward	= g_parts[anchor].related;

	if (related == PATH_SHARED)
	{
		return PATH_SHARED;
	}

	if (via == PATH_SHARED && onward == PATH_SHARED)
	{
		return PATH_ANCHOR;
	}

	if (related == PATH_EARLIER)
	{
		return PATH_EARLIER;
	}

	if (via != PATH_NONE && onward != PATH_NONE)
	{
		return PATH_ANCHOR;
	}

	return PATH_NONE;
}

// the component's space into the consumer's along the path
Affine related_space(uint component, uint anchor, uint path)
{
	Affine relation = g_to_consumer[component];
	if (path == PATH_ANCHOR)
	{
		relation = compose(g_to_consumer[anchor], g_to_anchor[component]);
	}

	return relation;
}
