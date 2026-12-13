// a bone's matrix and its algebra, for MergedSkeleton and Offset.
#ifndef BONES_HLSLI
#define BONES_HLSLI

// values computed different ways (an inverse, a product) never come out bit-equal;
// two count as one when they differ by less than this (metres for translations).
#define TOLERANCE		1e-3
// frames a component may go without an SO pass before it counts as gone: frame_number can advance by more than one between two drawn frames
#define RECENT			4

// what the last search for a bone pair two components share found
#define SEARCH_FOUND	1
#define SEARCH_NONE		2

// a bone's matrix: p' = rotation * p + translation
struct Affine
{
	row_major float3x3	rotation;
	float3				translation;
};

Affine identity_affine()
{
	Affine identity;
	identity.rotation = float3x3(1, 0, 0, 0, 1, 0, 0, 0, 1);
	identity.translation = 0;
	return identity;
}

// an Affine in a raw buffer, as a structured buffer packs it: three rotation rows, then the translation
#define AFFINE_ROW_BYTES	12
#define AFFINE_TRANSLATION	36
#define AFFINE_STRIDE		48

Affine load_affine(ByteAddressBuffer buffer, uint address)
{
	Affine affine;
	affine.rotation = float3x3(
		asfloat(buffer.Load3(address)),
		asfloat(buffer.Load3(address + AFFINE_ROW_BYTES)),
		asfloat(buffer.Load3(address + 2 * AFFINE_ROW_BYTES))
	);
	affine.translation = asfloat(buffer.Load3(address + AFFINE_TRANSLATION));
	return affine;
}

Affine load_affine(RWByteAddressBuffer buffer, uint address)
{
	Affine affine;
	affine.rotation = float3x3(
		asfloat(buffer.Load3(address)),
		asfloat(buffer.Load3(address + AFFINE_ROW_BYTES)),
		asfloat(buffer.Load3(address + 2 * AFFINE_ROW_BYTES))
	);
	affine.translation = asfloat(buffer.Load3(address + AFFINE_TRANSLATION));
	return affine;
}

void store_affine(RWByteAddressBuffer buffer, uint address, Affine affine)
{
	buffer.Store3(address, asuint(affine.rotation[0]));
	buffer.Store3(address + AFFINE_ROW_BYTES, asuint(affine.rotation[1]));
	buffer.Store3(address + 2 * AFFINE_ROW_BYTES, asuint(affine.rotation[2]));
	buffer.Store3(address + AFFINE_TRANSLATION, asuint(affine.translation));
}

float3 apply(Affine affine, float3 p)
{
	return mul(affine.rotation, p) + affine.translation;
}

// inner, then outer
Affine compose(Affine outer, Affine inner)
{
	Affine composed;
	composed.rotation = mul(outer.rotation, inner.rotation);
	composed.translation = apply(outer, inner.translation);
	return composed;
}

float3x3 inverse_matrix(float3x3 matrix3)
{
	float3	cofactor0	= cross(matrix3[1], matrix3[2]);
	float3	cofactor1	= cross(matrix3[2], matrix3[0]);
	float3	cofactor2	= cross(matrix3[0], matrix3[1]);
	float	determinant	= dot(matrix3[0], cofactor0);
	return transpose(float3x3(cofactor0, cofactor1, cofactor2)) / determinant;
}

Affine inverse_affine(Affine affine)
{
	Affine inverse;
	inverse.rotation = inverse_matrix(affine.rotation);
	inverse.translation = -mul(inverse.rotation, affine.translation);
	return inverse;
}

float difference(Affine left, Affine right)
{
	float3	rows	= max(abs(left.rotation[0] - right.rotation[0]), abs(left.rotation[1] - right.rotation[1]));
	float3	largest	= max(max(rows, abs(left.rotation[2] - right.rotation[2])), abs(left.translation - right.translation));
	return max(largest.x, max(largest.y, largest.z));
}

#endif
