// debugging: appends the consumer's relations, as Assemble used them, to a ring that frame analysis dumps
// (an external tool reads it, so its layout is fixed).
#include "Common.hlsli"

#define TRACE_RECORDS	2048

struct TracePair
{
	// 0 never searched, -1 none found, else bone * MAX_BONES + target bone + 1
	float	pair;
	float	wait;
	float	related;
};

struct TracePart
{
	float				first;
	float				count;
	float				valid;
	float				related;
	float				anchored;
	TracePair			to_consumer;
	TracePair			to_anchor;
	float				path;
	// the relation used
	row_major float3x3	rotation;
	float3				translation;
	// its first bone's translation, as gathered
	float3				first_bone;
	// of its last SO pass
	float				frame;
};

struct TraceRecord
{
	float		frame;
	float		consumer;
	float		components;
	float		character;
	float		anchor;
	TracePart	parts[MAX_COMPONENTS];
};

RWStructuredBuffer<TraceRecord>	trace		: register(u0);
// records written so far
RWBuffer<uint>					trace_count	: register(u2);
StructuredBuffer<StoredBone>	store		: register(t0);

Texture1D<float4> IniParams : register(t120);

#define consumer_index	((uint)IniParams[0].x)
#define component_count	IniParams[0].y
#define frame_number	IniParams[0].z
#define character_slot	IniParams[0].w

groupshared uint g_record;

TracePair traced_pair(Pairing pairing)
{
	TracePair traced;
	traced.pair = pairing.search == SEARCH_NONE ? -1 : 0;
	if (pairing.search == SEARCH_FOUND)
	{
		traced.pair = pairing.bones.x * MAX_BONES + pairing.bones.y + 1;
	}

	traced.wait = pairing.wait;
	traced.related = pairing.related;
	return traced;
}

// the consumer's relation from one component, as Assemble used it
TracePart traced_part(uint component, uint anchor)
{
	Part	part		= g_parts[component];
	uint	path		= component == consumer_index ? PATH_SELF : path_kind(component, anchor);
	Affine	relation	= related_space(component, anchor, path);

	TracePart traced;
	traced.first = part.first;
	traced.count = part.count;
	traced.valid = part.valid;
	traced.related = part.related;
	traced.anchored = part.anchored;

	traced.to_consumer = traced_pair(table[component].pairs[consumer_index]);
	traced.to_anchor = traced_pair(table[component].pairs[anchor]);

	traced.path = path;
	traced.rotation = relation.rotation;
	traced.translation = relation.translation;
	traced.first_bone = store[part.first].posed.translation;
	traced.frame = part.frame;
	return traced;
}

void write_header(uint record, uint anchor)
{
	trace[record].frame = frame_number;
	trace[record].consumer = consumer_index;
	trace[record].components = component_count;
	trace[record].character = character_slot;
	trace[record].anchor = anchor;
	trace_count[0] = g_record + 1;
}

[numthreads(MAX_COMPONENTS, 1, 1)]
void main(uint group_index : SV_GroupIndex)
{
	if (group_index == 0)
	{
		g_record = trace_count[0];
	}

	load_table(group_index, true);

	uint anchor = anchor_index();
	uint record = g_record % TRACE_RECORDS;
	if (group_index == 0)
	{
		write_header(record, anchor);
	}

	trace[record].parts[group_index] = traced_part(group_index, anchor);
}
