// for every component the consumer's mesh borrows from: the relation from its space into the consumer's, as of its last SO pass (see Pairs.hlsli).
// groups past the components relate to the anchor instead, for components sharing at most one bone with the consumer.
// when only one of the two was skinned this frame, its previous pose pairs with the other's.
#include "Common.hlsli"
#include "../../Character/Shaders/Pairs.hlsli"

ByteAddressBuffer store : register(t0);

Texture1D<float4> IniParams : register(t120);

#define CONSUMER		((uint)IniParams[0].x)
#define COMPONENTS		((uint)IniParams[0].y)
#define FRAME_NUMBER	IniParams[0].z

// where the component's and the target's bones are in store, and whether as posed the pass before
static uint	s_first;
static uint	s_target_first;
static bool	s_previous;
static bool	s_target_previous;

Affine stored_pose(uint merged, bool previous)
{
	Affine pose;
	if (previous)
		pose = load_affine(store, stored_address(merged) + STORED_PREVIOUS);
	else
		pose = load_affine(store, stored_address(merged) + STORED_POSED);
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
		table.Store(part_address(component, PART_ANCHORED), path);
	else
		table.Store(part_address(component, PART_RELATED), path);
}

void publish(uint component, bool anchored, Affine relation, uint path)
{
	if (anchored)
		store_affine(table, entry_address(component) + ENTRY_TO_ANCHOR, relation);
	else
		store_affine(table, entry_address(component) + ENTRY_TO_CONSUMER, relation);
	set_path(component, anchored, path);
}

// the consumer's own relation to the anchor serves every component reached through it
bool unneeded_component(uint component, uint target, uint anchor, bool anchored, bool borrows)
{
	bool used = g_borrowed[component];
	if (g_parts[component].valid != 1 || component == target)
	{
		return true;
	}

	return anchored ? anchor == CONSUMER || !used : !used && !(component == anchor && borrows);
}

// a kept pair's relation follows the pose: its bones move against each other's root spaces.
// without usable palettes the last good relation stays.
Pairing refreshed(Pairing pairing, bool usable)
{
	if (usable)
	{
		pairing.relation = relation_between(pairing.bones.x, pairing.bones.y);
	}

	return pairing;
}

// what this frame's search leaves for the next, and the relation it publishes
void record(uint component, uint target, bool anchored, bool unneeded, Pairing pairing, bool latched, bool search, bool searched, bool found, uint2 pair)
{
	if (unneeded)
	{
		bool itself = component == target && g_parts[component].valid == 1;
		publish(component, anchored, identity_affine(), itself ? PATH_SHARED : PATH_NONE);
		return;
	}

	if (latched)
	{
		store_pairing(table, pairing_address(component, target), pairing);
		publish(component, anchored, pairing.relation, PATH_SHARED);
		return;
	}

	pairing = after_search(pairing, search, searched, found, pair);

	if (found)
	{
		publish(component, anchored, pairing.relation, PATH_SHARED);
	}
	else
	{
		set_path(component, anchored, PATH_NONE);
	}

	store_pairing(table, pairing_address(component, target), pairing);
}

[numthreads(THREADS, 1, 1)]
void main(uint3 gid : SV_GroupID, uint group_index : SV_GroupIndex)
{
	// no early returns before the barriers: fxc rejects a sync after a data-dependent one
	load_table(group_index, false);
	bool borrows = borrows_any(group_index, CONSUMER);

	bool	anchored	= gid.x >= COMPONENTS;
	uint	component	= anchored ? gid.x - COMPONENTS : gid.x;
	uint	anchor		= anchor_index();
	uint	target		= anchored ? anchor : CONSUMER;

	Part	self			= g_parts[component];
	Part	other			= g_parts[target];
	bool	unneeded		= unneeded_component(component, target, anchor, anchored, borrows);
	uint	bones			= unneeded ? 0 : self.count;
	uint	target_bones	= unneeded ? 0 : other.count;

	bool fresh = self.frame == FRAME_NUMBER;
	bool target_fresh = other.frame == FRAME_NUMBER;

	s_first = self.first;
	s_previous = fresh && !target_fresh;
	s_target_first = other.first;
	s_target_previous = target_fresh && !fresh;
	load_translations(group_index, bones, target_bones);

	Pairing	pairing	= load_pairing(table, pairing_address(component, target));
	// a solved pair is kept as it is, never voted for again
	bool	latched	= !unneeded && pairing.related == 1;

	// a component not skinned lately (another outfit sharing the consumer) cannot match: it is not searched until it is skinned again.
	bool	current	= FRAME_NUMBER - self.frame <= RECENT && FRAME_NUMBER - other.frame <= RECENT;
	uint2	pair;
	bool	search	= !unneeded && !latched && current && may_search(pairing);
	bool	found	= search_pair(group_index, search, bones, target_bones, pair);

	if (group_index == 0)
	{
		bool usable = latched && current && pairing.bones.x < bones && pairing.bones.y < target_bones;
		pairing = refreshed(pairing, usable);
		record(component, target, anchored, unneeded, pairing, latched, search, bones * target_bones > 0, found, pair);
	}
}
