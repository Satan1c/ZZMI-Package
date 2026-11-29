// a component's search for a bone pair it shares with another (see Pairs.hlsli).
// needs Bones.hlsli first.
#ifndef PAIRING_HLSLI
#define PAIRING_HLSLI

// frames before a search that found nothing is retried; it may have seen an older palette
#define RETRY			64
#define RETRY_FOUND		4
// searches with no pair before giving up: the two share at most one bone
#define TRIES			3

// a source's search for a pair with one target
struct Pairing
{
	uint	search;
	// the pair, the source's bone then the target's
	uint2	bones;
	// after a search that found none: frames until the next
	int		wait;
	// searches that found none since, while none ever was
	uint	failures;
	// a relation was ever found, and the last one: the source's space into the target's
	uint	related;
	Affine	relation;
};

// not while a failed search waits, nor once it gave up without ever finding a pair
bool may_search(Pairing pairing)
{
	bool tried_out = pairing.related != 1 && pairing.failures >= TRIES;
	return !tried_out && (pairing.search != SEARCH_NONE || pairing.wait <= 0);
}

// after a search: when the next may run, and what it found
Pairing searched_pairing(Pairing pairing, bool found, uint2 pair)
{
	bool known = pairing.related == 1;
	pairing.wait = found ? 0 : known ? RETRY_FOUND : RETRY;
	pairing.failures = found || known ? 0 : pairing.failures + 1;
	pairing.search = found ? SEARCH_FOUND : SEARCH_NONE;

	if (found)
	{
		pairing.bones = pair;
	}

	return pairing;
}

#endif
