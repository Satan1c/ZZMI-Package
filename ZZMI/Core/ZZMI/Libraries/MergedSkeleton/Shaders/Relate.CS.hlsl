// for every component the consumer's mesh borrows from:
// the relation from its space into the consumer's, as of its last SO pass (see Pairs.hlsli).
// groups past the components relate to the anchor instead,
// for components sharing at most one bone with the consumer.
// when only one of the two was skinned this frame, its previous pose pairs with the other's.
#include "Common.hlsli"
#include "../../Character/Shaders/Pairs.hlsli"

StructuredBuffer<StoredBone> store : register(t0);

Texture1D<float4> IniParams : register(t120);

#define consumer		((uint)IniParams[0].x)
#define components		min((uint)IniParams[0].y, MAX_COMPONENTS)
#define frame_number	IniParams[0].z

groupshared bool g_used[MAX_COMPONENTS];

// where the component's and the target's bones are in store, and whether as posed the pass before
static uint	s_first;
static uint	s_target_first;
static bool	s_previous;
static bool	s_target_previous;

Affine stored_pose(uint merged, bool previous)
{
	Affine pose;
	if (previous)
	{
		pose = store[merged].previous;
	}
	else
	{
		pose = store[merged].posed;
	}
	return pose;
}

// the component's bones are the source of its pairing, the target's the target
Affine source_bone(uint bone)
{
	return stored_pose(s_first + bone, s_previous);
}

Affine target_bone_at(uint bone)
{
	return stored_pose(s_target_first + bone, s_target_previous);
}

void set_path(uint component, bool anchored, uint path)
{
	if (anchored)
	{
		table[component].part.anchored = path;
	}
	else
	{
		table[component].part.related = path;
	}
}

void publish(uint component, bool anchored, Affine relation, uint path)
{
	if (anchored)
		table[component].to_anchor = relation;
	else
		table[component].to_consumer = relation;
	set_path(component, anchored, path);
}

// whether the consumer borrows from any component; all threads take part
bool borrows_any(uint group_index)
{
	if (group_index < MAX_COMPONENTS)
	{
		g_used[group_index] = group_index != consumer && g_parts[group_index].valid == 1 && uses(consumer, group_index);
	}

	GroupMemoryBarrierWithGroupSync();

	bool borrows = false;
	for (uint component = 0; component < MAX_COMPONENTS; component++)
	{
		borrows = borrows || g_used[component];
	}

	return borrows;
}

// the consumer's own relation to the anchor serves every component reached through it
bool unneeded_component(uint component, uint target, uint anchor, bool anchored, bool borrows)
{
	bool used = g_used[component];
	if (g_parts[component].valid != 1 || component == target)
	{
		return true;
	}

	return anchored ? anchor == consumer || !used : !used && !(component == anchor && borrows);
}

struct Outcome
{
	bool	keep;
	bool	search;
	bool	searched;
	bool	found;
	uint2	pair;
};

// what this frame's kept pair or search leaves for the next, and the relation it publishes
void record(uint component, uint target, bool anchored, bool unneeded, Pairing pairing, Outcome o)
{
	if (unneeded)
	{
		bool itself = component == target && g_parts[component].valid == 1;
		publish(component, anchored, identity_affine(), itself ? PATH_SHARED : PATH_NONE);
		return;
	}

	if (o.search && o.searched)
	{
		pairing = searched_pairing(pairing, o.found, o.pair);
	}
	else if (!o.search)
	{
		pairing.wait = pairing.wait - 1;
	}

	if (o.keep || o.found)
	{
		pairing = found_pair(pairing, o.found ? o.pair : pairing.bones);
		publish(component, anchored, pairing.relation, PATH_SHARED);
	}
	else if (pairing.related == 1)
	{
		publish(component, anchored, pairing.relation, PATH_EARLIER);
	}
	else
	{
		set_path(component, anchored, PATH_NONE);
	}

	table[component].pairs[target] = pairing;
}

[numthreads(THREADS, 1, 1)]
void main(uint3 gid : SV_GroupID, uint group_index : SV_GroupIndex)
{
	// no early returns before the barriers: fxc rejects a sync after a data-dependent one
	load_table(group_index, false);
	bool borrows = borrows_any(group_index);

	bool	anchored	= gid.x >= components;
	uint	component	= anchored ? gid.x - components : gid.x;
	uint	anchor		= anchor_index();
	uint	target		= anchored ? anchor : consumer;

	Part	self			= g_parts[component];
	Part	other			= g_parts[target];
	bool	unneeded		= unneeded_component(component, target, anchor, anchored, borrows);
	uint	bones			= unneeded ? 0 : self.count;
	uint	target_bones	= unneeded ? 0 : other.count;

	bool fresh = self.frame == frame_number;
	bool target_fresh = other.frame == frame_number;

	s_first = self.first;
	s_previous = fresh && !target_fresh;
	s_target_first = other.first;
	s_target_previous = target_fresh && !fresh;
	load_translations(group_index, bones, target_bones);

	Pairing	pairing	= table[component].pairs[target];
	bool	usable	= !unneeded && pairing.search == SEARCH_FOUND && pairing.bones.x < bones && pairing.bones.y < target_bones;
	bool	keep	= holds(group_index, pairing, usable, bones, target_bones);

	// a component not skinned lately (another outfit sharing the consumer) cannot match:
	// the relation found before stands in until it is skinned again.
	bool	current	= frame_number - self.frame <= RECENT && frame_number - other.frame <= RECENT;
	uint2	pair;
	bool	search	= !unneeded && current && !keep && may_search(pairing);
	bool	found	= search_pair(group_index, search, bones, target_bones, pair);

	if (group_index == 0)
	{
		Outcome outcome = { keep, search, bones * target_bones > 0, found, pair };
		record(component, target, anchored, unneeded, pairing, outcome);
	}
}
