// Texture Debugger: one point per part of a cell, see Overlay.GS.hlsl.

struct VSToGS
{
	uint part : TEXCOORD0;
};

void main(uint id : SV_VertexID, out VSToGS output)
{
	output.part = id;
}
