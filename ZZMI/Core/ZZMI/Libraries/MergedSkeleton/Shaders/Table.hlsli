// a character's components, by local index: their bones at merged indices in one store, and how each relates to the consumer being merged.
#ifndef TABLE_HLSLI
#define TABLE_HLSLI

#define MAX_COMPONENTS	16
// all 32 bits; 1u << 32 is undefined, so a full word cannot be built by shifting
#define ALL_BITS	0xffffffff

// a merged bone, as of its component's last SO pass
struct StoredBone
{
	// as the game posed it, and as posed in the pass before
	Affine	posed;
	Affine	previous;
};

// the store in a raw buffer, as a structured one packed it: one StoredBone per merged index
#define STORED_POSED		0
#define STORED_PREVIOUS		AFFINE_STRIDE
#define STORED_STRIDE		(2 * AFFINE_STRIDE)

uint stored_address(uint merged)
{
	return merged * STORED_STRIDE;
}

// how a component reached the consumer; an external reader depends on these values
#define PATH_NONE		0
// through shared bones, as solved once
#define PATH_SHARED		2
// through the anchor's relation
#define PATH_ANCHOR		4
// the consumer itself
#define PATH_SELF		5

struct Part
{
	// merged index of its first bone, bones it owns (up to the next component's first), and bones its palette holds (up to $count)
	uint	first;
	uint	count;
	uint	size;
	uint	valid;
	// PATH_NONE or PATH_SHARED: its relation to the consumer, to the anchor
	uint	related;
	uint	anchored;
	// of its last SO pass
	float	frame;
};

// a Part in a raw buffer, tightly packed in declaration order
#define PART_FIRST		0
#define PART_COUNT		4
#define PART_SIZE		8
#define PART_VALID		12
#define PART_RELATED	16
#define PART_ANCHORED	20
#define PART_FRAME		24
#define PART_STRIDE		28

Part load_part(RWByteAddressBuffer buffer, uint address)
{
	uint4 head = buffer.Load4(address + PART_FIRST);
	uint3 tail = buffer.Load3(address + PART_RELATED);

	Part part;
	part.first = head.x;
	part.count = head.y;
	part.size = head.z;
	part.valid = head.w;
	part.related = tail.x;
	part.anchored = tail.y;
	part.frame = asfloat(tail.z);
	return part;
}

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

// the table in a raw buffer, as a structured one packed it: one Entry per local index
#define ENTRY_PART			0
#define ENTRY_PAIRS			PART_STRIDE
#define ENTRY_USED			(ENTRY_PAIRS + MAX_COMPONENTS * PAIRING_STRIDE)
#define ENTRY_TO_CONSUMER	(ENTRY_USED + MAX_BONES / 32 * 4)
#define ENTRY_TO_ANCHOR		(ENTRY_TO_CONSUMER + AFFINE_STRIDE)
#define ENTRY_STRIDE		(ENTRY_TO_ANCHOR + AFFINE_STRIDE)

RWByteAddressBuffer table : register(u1);

uint entry_address(uint component)
{
	return component * ENTRY_STRIDE;
}

uint part_address(uint component, uint field)
{
	return entry_address(component) + ENTRY_PART + field;
}

uint pairing_address(uint component, uint target)
{
	return entry_address(component) + ENTRY_PAIRS + target * PAIRING_STRIDE;
}

uint used_address(uint component, uint word)
{
	return entry_address(component) + ENTRY_USED + word * 4;
}

// loaded once per group
groupshared Part	g_parts[MAX_COMPONENTS];
groupshared Affine	g_to_consumer[MAX_COMPONENTS];
groupshared Affine	g_to_anchor[MAX_COMPONENTS];
groupshared bool	g_borrowed[MAX_COMPONENTS];

// needs at least MAX_COMPONENTS threads
void load_table(uint group_index, bool relations)
{
	if (group_index < MAX_COMPONENTS)
	{
		uint entry = entry_address(group_index);
		g_parts[group_index] = load_part(table, entry + ENTRY_PART);
		if (relations)
		{
			g_to_consumer[group_index] = load_affine(table, entry + ENTRY_TO_CONSUMER);
			g_to_anchor[group_index] = load_affine(table, entry + ENTRY_TO_ANCHOR);
		}
	}

	GroupMemoryBarrierWithGroupSync();
}

// the component with the most bones shares some with every other (spine, pelvis, head), so it links components that share at most one.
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
	// no early exit: search loops with a second exit failed on some AMD GPUs
	bool found = false;
	while (bone < end)
	{
		uint bits = min(32 - bone % 32, end - bone);
		uint mask = bits == 32 ? ALL_BITS : (1u << bits) - 1;
		found = found || ((table.Load(used_address(consumer, bone / 32)) >> (bone % 32)) & mask) != 0;

		bone += bits;
	}

	return found;
}

// whether the consumer borrows from any component; all threads take part
bool borrows_any(uint group_index, uint consumer)
{
	if (group_index < MAX_COMPONENTS)
	{
		g_borrowed[group_index] = group_index != consumer && g_parts[group_index].valid == 1 && uses(consumer, group_index);
	}

	GroupMemoryBarrierWithGroupSync();

	bool borrows = false;
	for (uint component = 0; component < MAX_COMPONENTS; component++)
	{
		borrows = borrows || g_borrowed[component];
	}

	return borrows;
}

// direct beats through the anchor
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

#endif
