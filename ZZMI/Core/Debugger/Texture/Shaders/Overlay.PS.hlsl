// Texture Debugger: shades a quad from Overlay.GS.hlsl: plate, glyph or thumbnail.
//
// CustomShader has no sampler to bind, so both textures are filtered by hand.
// the stock text printer point samples, which is only crisp at a 1:1 font scale.

// written by Textures.ini before every draw (contract in Overlay.GS.hlsl).
// this stage reads two of them.
#define PARAM_BASE 160

#define thumb_format	IniParams[PARAM_BASE].z
#define thumb_size		IniParams[PARAM_BASE + 2].zw

// straight alpha; the blend is pre-multiplied, so main() folds it in
#define COL_PLATE	float4(0.00, 0.00, 0.00, 0.85)
#define COL_TEXT	float3(1.00, 1.00, 1.00)
// plate of a slot the game's pixel shader does not declare
#define COL_PLATE_WARN	float4(0.80, 0.05, 0.05, 0.95)

#define MODE_BG -10.0
#define MODE_BG_WARN -11.0

Texture2D<float4>	tex				: register(t0);	// the slot being shown

// three weights of one mono face, sharing a cell size and advance table (guaranteed when generated together).
Texture2D<float>	font_regular	: register(t100);
Texture2D<float>	font_medium		: register(t101);
Texture2D<float>	font_bold		: register(t102);
Texture1D<float4>	IniParams		: register(t120);

#define FONT_REGULAR	0u
#define FONT_MEDIUM		1u
#define FONT_BOLD		2u

// single exit through an initialised local:
// returns inside the branches make fxc warn X4000, since face is interpolated and exhaustiveness is not provable.
float font_load(uint face, int2 texel)
{
	float value = 0;

	if (face == FONT_REGULAR)
	{
		value = font_regular.Load(int3(texel, 0));
	}
	else if (face == FONT_MEDIUM)
	{
		value = font_medium.Load(int3(texel, 0));
	}
	else
	{
		value = font_bold.Load(int3(texel, 0));
	}

	return value;
}

// 8 scalar components, so maxvertexcount is capped at 1024/8 = 128
struct GSToPS
{
	float4	pos		: SV_Position0;
	float4	data	: TEXCOORD0; // xy = uv or font pixel, z = mode, w = mip
};

// 16x6 grid of square cells, ASCII 0x20-0x7f
float2 font_cell_size()
{
	float font_width;
	float font_height;
	font_regular.GetDimensions(font_width, font_height);
	return float2(font_width, font_height) / float2(16, 6);
}

// formats that only carry data in .x, shown as grayscale, not red
bool is_single_channel(uint format)
{
	return (format >= 39 && format <= 43)	// R32_TYPELESS .. R32_SINT
		|| (format >= 53 && format <= 65)	// R16_TYPELESS .. A8_UNORM
		|| format == 80						// BC4_UNORM
		|| format == 81;					// BC4_SNORM
}

bool is_srgb(uint format)
{
	return format == 29
		|| format == 72
		|| format == 75
		|| format == 78
		|| format == 91
		|| format == 93
		|| format == 99;
}

// clamped to the glyph's own box: atlas cells are adjacent, so bilinear would pull in the neighbour's ink, and the shadow tap must stay in its glyph.
// the box is the advance width, not the cell:
// '_' fills its advance exactly, so clamping to the cell would fade the last half texel and notch every run of them.
float sample_font(uint face, float2 font_pixel, float2 cell_origin, float2 cell_size)
{
	// advance width is in the metadata cell, at the glyph's own column
	int2 cell_index = int2(cell_origin / cell_size);
	float advance = font_load(face, int2(15 * (int)cell_size.x + cell_index.x, 5 * (int)cell_size.y + cell_index.y * 2)) * 255;

	int2 min_texel = int2(cell_origin);
	int2 max_texel = int2(cell_origin) + int2(max(advance, 1.0) - 1, cell_size.y - 1);

	float2 texel_pos = font_pixel - 0.5;
	float2 base_texel = floor(texel_pos);
	float2 blend = texel_pos - base_texel;

	// both taps clamp from the unclamped index.
	// deriving high_texel from a clamped low_texel keeps blend at 0.5 while the pair straddles the edge:
	// a grey line down every glyph's left.
	int2 low_texel = clamp(int2(base_texel), min_texel, max_texel);
	int2 high_texel = clamp(int2(base_texel) + 1, min_texel, max_texel);

	float top_left = font_load(face, low_texel);
	float top_right = font_load(face, int2(high_texel.x, low_texel.y));
	float bottom_left = font_load(face, int2(low_texel.x, high_texel.y));
	float bottom_right = font_load(face, high_texel);

	return lerp(lerp(top_left, top_right, blend.x), lerp(bottom_left, bottom_right, blend.x), blend.y);
}

float4 sample_thumb(float2 uv, uint mip, int2 size)
{
	float2 texel_pos = uv * size - 0.5;
	float2 base_texel = floor(texel_pos);
	float2 blend = texel_pos - base_texel;
	int2 low_texel = clamp(int2(base_texel), int2(0, 0), size - 1);
	int2 high_texel = clamp(int2(base_texel) + 1, int2(0, 0), size - 1);

	float4 top_left = tex.Load(int3(low_texel, mip));
	float4 top_right = tex.Load(int3(high_texel.x, low_texel.y, mip));
	float4 bottom_left = tex.Load(int3(low_texel.x, high_texel.y, mip));
	float4 bottom_right = tex.Load(int3(high_texel, mip));

	return lerp(lerp(top_left, top_right, blend.x), lerp(bottom_left, bottom_right, blend.x), blend.y);
}

void main(GSToPS input, out float4 color : SV_Target0)
{
	float mode = input.data.z;

	if (mode < MODE_BG + 0.5)
	{
		float4 plate = mode < MODE_BG_WARN + 0.5 ? COL_PLATE_WARN : COL_PLATE;
		color = float4(plate.rgb * plate.a, plate.a);
		return;
	}

	if (mode < -0.5)
	{
		uint face = (uint)(-mode - 0.5); // -1/-2/-3 -> 0/1/2
		float2 font_pixel = input.data.xy;
		float2 cell_size = font_cell_size();
		float2 cell_origin = floor(font_pixel / cell_size) * cell_size;

		float ink = sample_font(face, font_pixel, cell_origin, cell_size);

		// one pixel drop shadow. fwidth is font texels per screen pixel, so the offset is a pixel at any font scale.
		// thin antialiased strokes go grey off 1:1, and a dark edge keeps them readable over a bright glyph.
		float2 shadow_offset = max(fwidth(font_pixel), 0.0001);
		float shadow_ink = sample_font(face, font_pixel - shadow_offset, cell_origin, cell_size);

		color = float4(COL_TEXT * ink, saturate(ink + shadow_ink * (1 - ink)));
		return;
	}

	uint mip = (uint)(input.data.w + 0.5);
	uint format = (uint)thumb_format;

	int2 size = max(int2(1, 1), int2(thumb_size) >> mip);
	float4 thumb_color = sample_thumb(input.data.xy, mip, size);

	if (is_single_channel(format))
	{
		thumb_color.rgb = thumb_color.x;
	}

	if (is_srgb(format))
	{
		thumb_color.rgb = pow(saturate(thumb_color.rgb), 1.0 / 2.2);
	}

	color = float4(saturate(thumb_color.rgb), 1);
}
