// Texture Debugger: lays out the header bar or one cell of the grid, and emits its plate, thumbnail and text quads.
//
// one invocation per part (Draw = 7, 0): a whole cell does not fit inside maxvertexcount(128).

// written by Textures.ini before every draw.
// moving BASE means renumbering the x/y/z/w assignments there too.
//   [BASE + 0] ps-t slot, match index, DXGI format, cell index
//   [BASE + 1] cell count, pass index, pass count, is header
//   [BASE + 2] stash used, array size, width, height
//   [BASE + 3] mip count, highest slot, IB shown, IB count
//   [BASE + 4] first index, last index, undeclared slot mask
#define PARAM_BASE 160

// all sizes in screen pixels, origin top left.
// FONT_SCALE and the header block also drive the click zones in Textures.ini
// (CommandList.Textures.Click); if they drift the panel still draws, but the zones stop lining up with the text.
//
// CELL_PX fits R8G8B8A8_UNORM_SRGB, the longest format name seen in practice, at FONT_SCALE.
// the fit scales both, so the format line never shrinks on its own. raise them together.
#define MARGIN_PX		24.0
#define THUMB_PX		114.0
#define CELL_PX			220.0
#define CELL_GAP_PX		10.0
#define LABEL_GAP_PX	5.0
#define ROW_GAP_PX		14.0
#define HEADER_GAP_PX	10.0
#define FONT_SCALE		0.875

// cells per row: the count needing the fewest rows, then the fullest last row.
#define COLS_MIN		4u
#define COLS_MAX		6u

// fixed bar, not derived from the grid.
// the grid moves and resizes with the cell count and vanishes on a pass with nothing to show, which would take the click zones with it.
#define HEADER_TOP_FRAC	0.27
#define HINT_COL_PX		132.0
#define HINT_COUNT		5u
#define HEADER_W_PX		(HINT_COUNT * HINT_COL_PX)
// the index range is reference, not headline, so it is drawn smaller and lighter.
#define STATE_SUB_SCALE	0.75

// a quad's mode: the plate, a glyph in font -1-<index>, or the thumbnail
#define MODE_BG		-10.0
#define MODE_BG_WARN	-11.0
#define MODE_THUMB	0.0

// bit n of the mask: the game's pixel shader does not declare ps-tn
#define UNDECLARED_BIT	1u

// records in FormatNames.txt, names in DXGI_FORMAT order
#define FMT_STRIDE	32
#define FMT_COUNT	116

Texture2D<float4>	tex				: register(t0);	// the slot being shown

// three weights of one mono face, sharing a cell size and advance table (guaranteed when generated together).
Texture2D<float>	font_regular	: register(t100);
Texture2D<float>	font_medium		: register(t101);
Texture2D<float>	font_bold		: register(t102);
Buffer<uint>		format_names	: register(t103);
Texture1D<float4>	IniParams		: register(t120);

#define FONT_REGULAR	0u
#define FONT_MEDIUM		1u
#define FONT_BOLD		2u

#define resolution IniParams[0].xy

struct VSToGS
{
	uint part : TEXCOORD0;
};

// 8 scalar components, so maxvertexcount is capped at 1024/8 = 128
struct GSToPS
{
	float4	pos		: SV_Position0;
	float4	data	: TEXCOORD0; // xy = uv or font pixel, z = mode, w = mip
};

struct FontAtlas
{
	float2	cell;	// one glyph cell, pixels
	int2	meta;	// top left of the cell holding the advance table
};

struct TextPen
{
	float2	pos;	// top left of the glyph, pixels
	float	scale;
	uint	face;
};

struct TextureInfo
{
	uint	slot;
	float	match;
	uint	format;
	uint	cell;
	uint	width;
	uint	height;
	uint	mips;
	uint	array;
};

struct OverlayState
{
	uint	cell_count;	// cells in the grid
	uint	pass_index;	// which pass is on screen: "pass" is reserved in fxc
	uint	pass_count;
	uint	ib_shown;
	uint	ib_count;
	uint	max_slot;
	uint2	range;		// first and last index of the part on screen
	uint	undeclared;	// bit per slot, see UNDECLARED_BIT
	bool	header;		// this draw is the header bar, not a cell
	bool	stash;		// the snapshot came from the game hook's stash
};

struct Grid
{
	float	scale;
	uint	column_count;
	float	left;
	float	top;
	float	cell_width;
	float	cell_height;
	float	thumb_size;
	float	line_height;
};

static FontAtlas	s_atlas;
static TextPen		s_pen;
static float2		s_res;

static const uint POW10[7] = { 1, 10, 100, 1000, 10000, 100000, 1000000 };

// single exit through an initialised local:
// returns inside the branches make fxc warn X4000 in the pixel shader, where face is interpolated and the branches are not provably exhaustive.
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

void load_atlas()
{
	// 16x6 cells of ASCII 0x20-0x7f; the last cell holds each glyph's width and height
	float font_width;
	float font_height;
	font_regular.GetDimensions(font_width, font_height);
	s_atlas.cell = float2(font_width, font_height) / float2(16, 6);
	s_atlas.meta = int2(15 * s_atlas.cell.x, 5 * s_atlas.cell.y);
}

TextureInfo load_texture()
{
	float4 identity_row = IniParams[PARAM_BASE];
	float4 size_row = IniParams[PARAM_BASE + 2];
	float4 mip_row = IniParams[PARAM_BASE + 3];

	TextureInfo info;

	info.slot	= (uint)identity_row.x;
	info.match	= identity_row.y;
	info.format	= (uint)identity_row.z;
	info.cell	= (uint)identity_row.w;

	info.array	= (uint)max(size_row.y, 1.0);
	info.width	= (uint)size_row.z;
	info.height	= (uint)size_row.w;

	info.mips	= (uint)mip_row.x;
	return info;
}

OverlayState load_state()
{
	float4 count_row	= IniParams[PARAM_BASE + 1];
	float4 stash_row	= IniParams[PARAM_BASE + 2];
	float4 ib_row		= IniParams[PARAM_BASE + 3];
	float4 range_row	= IniParams[PARAM_BASE + 4];

	OverlayState state;

	state.cell_count	= (uint)count_row.x;
	state.pass_index	= (uint)count_row.y;
	state.pass_count	= (uint)count_row.z;
	state.header		= count_row.w > 0.5;
	state.stash			= stash_row.x > 0.5;

	state.max_slot		= (uint)ib_row.y;
	state.ib_shown		= (uint)ib_row.z;
	state.ib_count		= (uint)ib_row.w;

	state.range			= uint2(range_row.xy);
	state.undeclared	= (uint)range_row.z;
	return state;
}

bool is_undeclared(OverlayState state, uint slot)
{
	return ((state.undeclared >> slot) & UNDECLARED_BIT) != 0;
}

float2 get_char_dimensions(uint char_code)
{
	int2 meta_pos;
	float2 size;

	meta_pos.x = s_atlas.meta.x + (char_code % 16);
	meta_pos.y = s_atlas.meta.y + (int(char_code / 16) - 2) * 2;

	size.x = font_load(s_pen.face, meta_pos) * 255;
	meta_pos.y++;
	size.y = font_load(s_pen.face, meta_pos) * 255;

	return size;
}

// rect = (left, top, right, bottom) in pixels, y growing down from the top
void emit_quad(float4 rect, float4 uv, float mode, float mip, inout TriangleStream<GSToPS> ostream)
{
	float4 ndc;
	ndc.xz = rect.xz / s_res.x * 2 - 1;
	ndc.yw = 1 - rect.yw / s_res.y * 2;

	GSToPS vertex;
	vertex.data.z = mode;
	vertex.data.w = mip;

	vertex.pos = float4(ndc.xw, 0, 1);
	vertex.data.xy = uv.xw;
	ostream.Append(vertex);

	vertex.pos = float4(ndc.zw, 0, 1);
	vertex.data.xy = uv.zw;
	ostream.Append(vertex);

	vertex.pos = float4(ndc.xy, 0, 1);
	vertex.data.xy = uv.xy;
	ostream.Append(vertex);

	vertex.pos = float4(ndc.zy, 0, 1);
	vertex.data.xy = uv.zy;
	ostream.Append(vertex);

	ostream.RestartStrip();
}

void emit_char(uint char_code, inout TriangleStream<GSToPS> ostream)
{
	float2 char_size = get_char_dimensions(char_code);

	// space advances the cursor but needs no geometry
	if (char_code > ' ' && char_code < 0x7f)
	{
		float glyph_width = char_size.x * s_pen.scale;
		float glyph_height = s_atlas.cell.y * s_pen.scale;
		float width_fraction = char_size.x / s_atlas.cell.x;
		float2 glyph_origin = float2((char_code % 16) * s_atlas.cell.x, (int(char_code / 16) - 2) * s_atlas.cell.y);

		// s_pen.pos per component on purpose: a vector add on it loses fxc's MAD fusion (~230 instructions)
		emit_quad(
			float4(s_pen.pos, s_pen.pos.x + glyph_width, s_pen.pos.y + glyph_height),
			float4(glyph_origin, glyph_origin + float2(width_fraction * s_atlas.cell.x, s_atlas.cell.y)),
			-1.0 - s_pen.face,
			0,
			ostream
		);
	}

	s_pen.pos.x += char_size.x * s_pen.scale;
}

uint digits(uint value)
{
	return value >= 1000000 ? 7 : value >= 100000 ? 6 : value >= 10000 ? 5
		: value >= 1000 ? 4 : value >= 100 ? 3 : value >= 10 ? 2 : 1;
}

// monospace, so a string's width is known before emitting it
void fit_chars(uint count, float avail)
{
	float need = count * get_char_dimensions('0').x * s_pen.scale;
	if (need > avail && need > 0)
	{
		s_pen.scale *= avail / need;
	}
}

void emit_uint(uint value, inout TriangleStream<GSToPS> ostream)
{
	bool started = false;

	[unroll]
	for (int place = 6; place >= 0; place--)
	{
		uint digit = (value / POW10[place]) % 10;
		if (digit != 0 || started || place == 0)
		{
			started = true;
			emit_char('0' + digit, ostream);
		}
	}
}

// the classifier's answer, e.g. 3535.003;
// negatives are explained in the game hooks of Textures.ini.
void emit_match(float match_value, inout TriangleStream<GSToPS> ostream)
{
	if (match_value < -1.5)
	{
		return;
	}

	if (match_value < 0)
	{
		emit_char('?', ostream);
		return;
	}

	if (match_value == 0)
	{
		emit_char('n', ostream);
		emit_char('o', ostream);
		emit_char('n', ostream);
		emit_char('e', ostream);
		return;
	}

	uint int_part = (uint)match_value;
	uint frac_part = (uint)round(frac(match_value) * 1000.0);
	if (frac_part >= 1000)
	{
		int_part += 1;
		frac_part -= 1000;
	}

	emit_uint(int_part, ostream);
	emit_char('.', ostream);
	emit_char('0' + (frac_part / 100) % 10, ostream);
	emit_char('0' + (frac_part / 10) % 10, ostream);
	emit_char('0' + frac_part % 10, ostream);
}

// DXGI format name, e.g. BC7_UNORM_SRGB.
// counted first (the longest is 26 characters) so the font can shrink to fit the cell.
void emit_format(uint format, float avail, inout TriangleStream<GSToPS> ostream)
{
	if (format >= FMT_COUNT)
	{
		emit_char('f', ostream);
		emit_uint(format, ostream);
		return;
	}

	uint record_start = format * FMT_STRIDE;
	uint name_length = 0;

	// records are space padded, and no format name contains a space
	[loop]
	for (uint i = 0; i < 28; i++)
	{
		if (format_names[record_start + i] <= ' ')
		{
			break;
		}

		name_length++;
	}

	fit_chars(name_length, avail);

	[loop]
	for (uint j = 0; j < name_length; j++)
	{
		emit_char(format_names[record_start + j], ostream);
	}
}

// fewest rows, then the fullest last row: 8 cells go 4+4 not 5+3, 10 go 5+5 not 6+4, 12 go 6+6 not 5+5+2.
uint pick_cols(uint cell_count)
{
	uint columns = COLS_MIN;
	uint rows = (cell_count + COLS_MIN - 1) / COLS_MIN;
	uint empty_slots = rows * COLS_MIN - cell_count;

	[unroll]
	for (uint candidate = COLS_MIN + 1; candidate <= COLS_MAX; candidate++)
	{
		uint candidate_rows = (cell_count + candidate - 1) / candidate;
		uint candidate_pad = candidate_rows * candidate - cell_count;
		if (candidate_rows < rows || (candidate_rows == rows && candidate_pad < empty_slots))
		{
			columns = candidate;
			rows = candidate_rows;
			empty_slots = candidate_pad;
		}
	}

	return columns;
}

float header_top()
{
	return s_res.y * HEADER_TOP_FRAC;
}

// header and cells both build this from the cell count, so they always line up.
Grid get_grid(uint cell_count)
{
	Grid grid;
	grid.column_count = pick_cols(cell_count);
	uint rows = max(1u, (cell_count + grid.column_count - 1) / grid.column_count);

	// the grid hangs below the two-line header bar, which does not scale
	grid.top = header_top() + 2 * s_atlas.cell.y * FONT_SCALE + HEADER_GAP_PX;

	// shrink uniformly to whichever axis runs out first.
	// cell height is a sum of scaled terms, so it divides out the same way the width does.
	float cell_step = CELL_PX + CELL_GAP_PX;
	float cell_height = THUMB_PX + LABEL_GAP_PX + 4 * s_atlas.cell.y * FONT_SCALE;
	float fit_x = (s_res.x - 2 * MARGIN_PX) / (grid.column_count * cell_step);
	float fit_y = (s_res.y - grid.top - MARGIN_PX)
		/ (rows * cell_height + (rows - 1) * ROW_GAP_PX);
	grid.scale = min(1.0, min(fit_x, fit_y));

	grid.cell_width		= CELL_PX * grid.scale;
	grid.thumb_size		= THUMB_PX * grid.scale;
	grid.line_height	= s_atlas.cell.y * FONT_SCALE * grid.scale;
	grid.cell_height	= cell_height * grid.scale;

	// a grid too small to fill one row is only as wide as its cells, so it centres on them rather than on an empty column
	float span = (float)max(1u, min(grid.column_count, cell_count));
	grid.left = (s_res.x - (span * cell_step - CELL_GAP_PX) * grid.scale) * 0.5;
	return grid;
}

// top left of a cell, and the top of its first text line
void get_cell(Grid grid, uint cell, out float cell_x, out float cell_y, out float text_y)
{
	float cell_step = (CELL_PX + CELL_GAP_PX) * grid.scale;
	cell_x = grid.left + (cell % grid.column_count) * cell_step;
	cell_y = grid.top + (cell / grid.column_count) * (grid.cell_height + ROW_GAP_PX * grid.scale);
	text_y = cell_y + grid.thumb_size + LABEL_GAP_PX * grid.scale;
}

// the bar, then line 1 up to the index range.
// split there: a seven digit range on either side would put the whole line past maxvertexcount.
void emit_header_state(OverlayState state, float left, float top, inout TriangleStream<GSToPS> ostream)
{
	float pad = 4;
	float line_height = s_atlas.cell.y * FONT_SCALE;

	emit_quad(
		float4(
			left - pad,
			top - pad,
			left + HEADER_W_PX + pad,
			top + 2 * line_height + pad
		),
		float4(0, 0, 0, 0),
		MODE_BG,
		0,
		ostream
	);

	s_pen.face = FONT_BOLD;
	s_pen.pos = float2(left, top);

	emit_char('p', ostream);
	emit_char('a', ostream);
	emit_char('s', ostream);
	emit_char('s', ostream);
	emit_char(' ', ostream);

	emit_uint(state.pass_index + 1, ostream);
	emit_char('/', ostream);
	emit_uint(state.pass_count, ostream);

	emit_char(' ', ostream);
	emit_char(' ', ostream);
	emit_char('i', ostream);
	emit_char('b', ostream);
	emit_char(' ', ostream);

	// first index and first + index count, to match match_first_index / match_index_count.
	// shifted down by the size difference so both share a baseline.
	s_pen.face = FONT_REGULAR;
	s_pen.scale = FONT_SCALE * STATE_SUB_SCALE;
	s_pen.pos.y = top + s_atlas.cell.y * (FONT_SCALE - s_pen.scale);

	emit_char('(', ostream);
	emit_uint(state.range.x, ostream);
	emit_char(':', ostream);
	emit_uint(state.range.y, ostream);
	emit_char(')', ostream);
}

// rest of line 1. monospace, so columns are character counts, but the range emit_header_state drew is smaller, so it is measured at its own scale.
void emit_header_rest(OverlayState state, float left, float top, inout TriangleStream<GSToPS> ostream)
{
	float advance		= get_char_dimensions('0').x;
	uint headline_chars	= 5 + digits(state.pass_index + 1) + 1 + digits(state.pass_count) + 2 + 3;
	uint range_chars	= 1 + digits(state.range.x) + 1 + digits(state.range.y) + 1;

	s_pen.face = FONT_BOLD;
	s_pen.scale = FONT_SCALE;
	s_pen.pos = float2(
		left + (headline_chars + 1) * advance * FONT_SCALE
			+ range_chars * advance * FONT_SCALE * STATE_SUB_SCALE,
		top
	);

	emit_uint(state.ib_shown + 1, ostream);
	emit_char('/', ostream);
	emit_uint(state.ib_count, ostream);

	emit_char(' ', ostream);
	emit_char(' ', ostream);
	// the source the snapshot came from, not the one asked for
	if (state.stash)
	{
		emit_char('s', ostream);
		emit_char('t', ostream);
		emit_char('a', ostream);
		emit_char('s', ostream);
		emit_char('h', ostream);
	}
	else
	{
		emit_char('l', ostream);
		emit_char('i', ostream);
		emit_char('v', ostream);
		emit_char('e', ostream);
	}

	emit_char(' ', ostream);
	emit_char(' ', ostream);

	emit_char('t', ostream);
	emit_char('0', ostream);
	emit_char('-', ostream);
	emit_char('t', ostream);
	emit_uint(state.max_slot, ostream);
}

// one key hint per part at a fixed column, each a click zone (see CommandList.Textures.Click)
void emit_hint(uint part, float left, float top, inout TriangleStream<GSToPS> ostream)
{
	s_pen.face = FONT_REGULAR;
	s_pen.scale = FONT_SCALE;
	float line_height = s_atlas.cell.y * FONT_SCALE;

	s_pen.pos = float2(left + (part - 1) * HINT_COL_PX, top + line_height);

	if (part == 1)
	{
		emit_char('[', ostream);
		emit_char('T', ostream);
		emit_char(']', ostream);

		emit_char(' ', ostream);
		emit_char('h', ostream);
		emit_char('i', ostream);
		emit_char('d', ostream);
		emit_char('e', ostream);
	}
	else if (part == 2)
	{
		emit_char('[', ostream);
		emit_char('N', ostream);
		emit_char(']', ostream);

		emit_char(' ', ostream);
		emit_char('p', ostream);
		emit_char('a', ostream);
		emit_char('s', ostream);
		emit_char('s', ostream);
	}
	else if (part == 3)
	{
		emit_char('[', ostream);
		emit_char('M', ostream);
		emit_char(']', ostream);

		emit_char(' ', ostream);
		emit_char('s', ostream);
		emit_char('o', ostream);
		emit_char('u', ostream);
		emit_char('r', ostream);
		emit_char('c', ostream);
		emit_char('e', ostream);
	}
	else if (part == 4)
	{
		emit_char('[', ostream);
		emit_char('G', ostream);
		emit_char(']', ostream);

		emit_char(' ', ostream);
		emit_char('s', ostream);
		emit_char('l', ostream);
		emit_char('o', ostream);
		emit_char('t', ostream);
		emit_char('s', ostream);
	}
	else if (part == 5)
	{
		emit_char('[', ostream);
		emit_char('B', ostream);
		emit_char(']', ostream);

		emit_char(' ', ostream);
		emit_char('i', ostream);
		emit_char('b', ostream);
	}
}

// plate and thumbnail, centred, with a mip close to its on-screen size
void emit_cell_plate(Grid grid, float cell_x, float cell_y, bool undeclared, inout TriangleStream<GSToPS> ostream)
{
	float pad = 3 * grid.scale;

	emit_quad(
		float4(
			cell_x - pad,
			cell_y - pad,
			cell_x + grid.cell_width + pad,
			cell_y + grid.cell_height + pad
		),
		float4(0, 0, 0, 0),
		undeclared ? MODE_BG_WARN : MODE_BG,
		0,
		ostream
	);

	// skipped when t0 is not a plain Texture2D, so the labels still draw
	uint srv_width;
	uint srv_height;
	uint srv_mips;
	tex.GetDimensions(0, srv_width, srv_height, srv_mips);
	if (srv_width == 0)
	{
		return;
	}

	float thumb_x = cell_x + (grid.cell_width - grid.thumb_size) * 0.5;
	float mip = max(0.0, floor(log2(max((float)srv_width, 1.0) / max(grid.thumb_size, 1.0))));
	mip = min(mip, max(0.0, (float)srv_mips - 1));
	emit_quad(
		float4(thumb_x, cell_y, thumb_x + grid.thumb_size, cell_y + grid.thumb_size),
		float4(0, 0, 1, 1),
		MODE_THUMB,
		mip,
		ostream
	);
}

[maxvertexcount(128)]
void main(point VSToGS input[1], inout TriangleStream<GSToPS> ostream)
{
	uint part = input[0].part;

	load_atlas();
	s_res = resolution;
	s_pen.face = FONT_REGULAR;
	s_pen.scale = FONT_SCALE;

	OverlayState state = load_state();

	// the header is drawn even with nothing to show, so its controls stay clickable on a pass that binds no textures
	if (!state.header && state.cell_count == 0)
	{
		return;
	}

	if (state.header)
	{
		float left = (s_res.x - HEADER_W_PX) * 0.5;
		float top = header_top();

		if (part == 0)
		{
			emit_header_state(state, left, top, ostream);
		}
		else if (part == 6)
		{
			emit_header_rest(state, left, top, ostream);
		}
		else
		{
			emit_hint(part, left, top, ostream);
		}

		return;
	}

	TextureInfo info = load_texture();
	Grid grid = get_grid(state.cell_count);
	s_pen.scale = FONT_SCALE * grid.scale;

	float cell_x;
	float cell_y;
	float text_y;
	get_cell(grid, info.cell, cell_x, cell_y, text_y);

	if (part == 0)
	{
		bool undeclared = is_undeclared(state, info.slot);
		emit_cell_plate(grid, cell_x, cell_y, undeclared, ostream);
		return;
	}

	s_pen.pos = float2(cell_x, text_y + (part - 1) * grid.line_height);

	if (part == 1)
	{
		s_pen.face = FONT_BOLD;
		emit_char('t', ostream);
		emit_uint(info.slot, ostream);

		if (is_undeclared(state, info.slot))
		{
			emit_char(' ', ostream);
			emit_char('!', ostream);
		}
	}
	else if (part == 2)
	{
		// the answer the overlay exists to print, so it gets the heaviest weight
		s_pen.face = FONT_BOLD;
		emit_match(info.match, ostream);
	}
	else if (part == 3)
	{
		// size, mip count and array size: what the SlotFix rules test
		fit_chars(
			digits(info.width) + digits(info.height) + digits(info.mips) + digits(info.array) + 5,
			grid.cell_width
		);

		emit_uint(info.width, ostream);
		emit_char('x', ostream);
		emit_uint(info.height, ostream);
		emit_char(' ', ostream);

		emit_char('m', ostream);
		emit_uint(info.mips, ostream);
		emit_char(' ', ostream);

		emit_char('a', ostream);
		emit_uint(info.array, ostream);
	}
	else if (part == 4)
	{
		s_pen.face = FONT_MEDIUM;
		emit_format(info.format, grid.cell_width, ostream);
	}
}
