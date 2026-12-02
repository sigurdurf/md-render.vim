vim9script
# Turns the parsed document into conceals, virtual text and highlights.

import autoload 'md_render/config.vim'
import autoload 'md_render/draw.vim'
import autoload 'md_render/parse.vim'
import autoload 'md_render/inline.vim'
import autoload 'md_render/tables.vim'
import autoload 'md_render/mermaid.vim'
import autoload 'md_render/codesyntax.vim'

# ---------------------------------------------------------------------------
# Inline elements (rendered first so tables can measure the result)

const EM_HL = {bold: 'MdRenderBold', italic: 'MdRenderItalic', strike: 'MdRenderStrike'}

def RenderInline(ctx: any, spans: list<list<number>>, refs: dict<any>)
  var lines = ctx.lines
  var text = ''
  var bases: list<number> = []
  for [row, sc, ec] in spans
    if !empty(bases)
      text ..= "\n"
    endif
    bases->add(len(text))
    text ..= strpart(lines[row], sc, ec - sc)
  endfor
  if text !~ '[`*_~\\&<\[]'
    return
  endif

  # byte offset in `text` -> [row, col]
  var Pos = (off: number): list<number> => {
    var k = 0
    while k < len(spans) - 1 && off > bases[k] + (spans[k][2] - spans[k][1])
      k += 1
    endwhile
    return [spans[k][0], spans[k][1] + off - bases[k]]
  }
  var Conceal = (s: number, e: number) => {
    var [sr, sc] = Pos(s)
    var [er, ec] = Pos(e)
    draw.Conceal(sr, sc, er, ec)
  }
  var Hl = (s: number, e: number, hl: string, prio: number) => {
    var [sr, sc] = Pos(s)
    var [er, ec] = Pos(e)
    draw.Highlight(sr, sc, er, ec, hl, prio)
  }

  var opts = ctx.opts
  for tok in inline.Parse(text, refs)
    if tok.k == 'conceal'
      Conceal(tok.s, tok.e)
    elseif tok.k == 'code'
      Hl(tok.s, tok.e, 'MdRenderCodeInline', 90)
    elseif tok.k == 'em'
      Hl(tok.s, tok.e, EM_HL[tok.kind], 70)
    elseif tok.k == 'entity'
      var [sr, sc] = Pos(tok.s)
      var [er, ec] = Pos(tok.e)
      if sr == er
        draw.Replace(sr, sc, ec, tok.ch)
      endif
    elseif tok.k == 'link' && opts.links
      Conceal(tok.s, tok.ts)
      Conceal(tok.te, tok.e)
      var icon = tok.image ? opts.icons.image : opts.icons.link
      if icon != ''
        var [r, c] = Pos(tok.ts)
        draw.Inline(r, c, icon, 'MdRenderLink')
      endif
      Hl(tok.ts, tok.te, 'MdRenderLink', draw.PRIORITY)
    elseif tok.k == 'autolink' && opts.links
      Conceal(tok.s, tok.s + 1)
      Conceal(tok.e - 1, tok.e)
      var icon = opts.icons.link
      if icon != ''
        var [r, c] = Pos(tok.s + 1)
        draw.Inline(r, c, icon, 'MdRenderLink')
      endif
      Hl(tok.s, tok.e, 'MdRenderLink', draw.PRIORITY)
    endif
  endfor
enddef

# ---------------------------------------------------------------------------
# Block elements

def HeadingLine(ctx: any, row: number, hl: string)
  var line = ctx.lines[row]
  if !ctx.opts.headings.background
    draw.Highlight(row, 0, row, len(line), hl, 80)
    return
  endif
  var bg = hl .. 'Bg'
  draw.Highlight(row, 0, row, len(line), [hl, bg], 80)
  # a bar as wide as the render width, not the whole (possibly ultra-wide) window.
  # Vim wraps on the raw width (concealed text still counts), so measure the raw
  # text plus inserted virtual text; otherwise the bar spills onto a second row.
  var target = ctx.opts.headings.width == 'full' ? ctx.win_width : ctx.width
  var fill = target - draw.WrapWidth(row)
  if fill > 0
    draw.Inline(row, len(line), repeat(' ', fill), bg, 250)
  endif
enddef

# A rule across the render width in place of `row` from `col` on.
def Rule(ctx: any, row: number, col: number, char: string, hl: string)
  var line = ctx.lines[row]
  var raw = strdisplaywidth(line)
  var n = min([ctx.width, ctx.win_width - raw]) - strdisplaywidth(strpart(line, 0, col))
  draw.Conceal(row, col, row, len(line))
  if n > 0
    draw.Inline(row, col, repeat(char, n / max([strdisplaywidth(char), 1])), hl)
  endif
enddef

def Atx(ctx: any, b: dict<any>)
  var hl = 'MdRenderH' .. b.level
  var icon = get(ctx.opts.icons.headings, b.level - 1, '')
  draw.Replace(b.row, b.sc, b.ec, icon, ctx.opts.headings.background ? [hl, hl .. 'Bg'] : hl)
  HeadingLine(ctx, b.row, hl)
enddef

def Setext(ctx: any, b: dict<any>)
  var hl = 'MdRenderH' .. b.level
  for row in range(b.sr, b.ur - 1)
    HeadingLine(ctx, row, hl)
  endfor
  Rule(ctx, b.ur, 0, b.level == 1 ? '═' : '─', hl)
enddef

def Item(ctx: any, b: dict<any>)
  var opts = ctx.opts
  if b.ordered
    draw.Highlight(b.row, b.msc, b.row, b.mec, 'MdRenderBullet')
  elseif !empty(b.task)
    # the checkbox replaces the bullet
    draw.Conceal(b.row, b.msc, b.row, b.task.sc)
  else
    var icons = opts.icons.bullets
    draw.Replace(b.row, b.msc, b.msc + 1, icons[(b.depth - 1) % len(icons)], 'MdRenderBullet')
  endif
  if !empty(b.task)
    var checked = b.task.checked
    var icon = checked ? opts.icons.checked : opts.icons.unchecked
    draw.Replace(b.row, b.task.sc, b.task.ec, icon, checked ? 'MdRenderChecked' : 'MdRenderUnchecked')
    if checked && opts.dim_checked
      draw.Highlight(b.row, b.task.ec, b.er, len(ctx.lines[b.er]), 'MdRenderCheckedText')
    endif
  endif
enddef

def Quote(ctx: any, b: dict<any>)
  # only the outermost quote; nested markers are found by scanning the line prefix
  if b.nested
    return
  endif
  var opts = ctx.opts
  var callout = {}
  var [r0, c0] = b.rowcols[0]
  var head = strpart(ctx.lines[r0], c0)
  var kind = matchstr(head, '^[ \t>]*\[!\zs\a\+\ze\]')
  if kind != '' && has_key(opts.callouts, tolower(kind))
    var s = c0 + len(matchstr(head, '^[ \t>]*'))
    callout = {row: r0, sc: s, ec: s + len(kind) + 3, def: opts.callouts[tolower(kind)]}
  endif
  var bar_hl = empty(callout) ? 'MdRenderQuote' : callout.def.hl
  for [row, col] in b.rowcols
    var line = ctx.lines[row]
    var c = col
    while c < len(line)
      var ch = strpart(line, c, 1)
      if ch == '>'
        draw.Replace(row, c, c + 1, opts.quote, bar_hl)
      elseif ch != ' ' && ch != "\t"
        break
      endif
      c += 1
    endwhile
  endfor
  if !empty(callout)
    var d = callout.def
    # (one line: Vim9 can't split the arguments of a call into a not yet loaded autoload script)
    var chunks = [[d.icon .. ' ', d.hl], [d.title, d.hl .. 'Title']]
    draw.Replace(callout.row, callout.sc, callout.ec, chunks)
  endif
enddef

def CodeLabel(ctx: any, lang: string): list<any>
  var chunks = []
  if ctx.opts.code.icon && exists('*WebDevIconsGetFileTypeSymbol')
    var icon = call('WebDevIconsGetFileTypeSymbol', ['x.' .. lang])
    if type(icon) == v:t_string && icon != ''
      chunks->add([' ' .. icon, 'MdRenderCodeLabel'])
    endif
  endif
  chunks->add([' ' .. lang .. ' ', 'MdRenderCodeLabel'])
  return chunks
enddef

# Draw a code block as a box sized to its content (not the window).
# `fences`: rows holding ``` fences (their text is hidden).
# `label`: chunks shown at the right edge of the first code line.
def CodeBox(ctx: any, sr: number, er: number, col: number, first: number, fences: list<number>, label: list<any>)
  var o = ctx.opts.code
  var pad = get(o, 'padding', 0)
  var hl = 'MdRenderCode'
  var indent = strdisplaywidth(strpart(ctx.lines[sr], 0, col))

  var widths = ctx.code_widths
  var WidthOf = (row: number): number => index(fences, row) >= 0 ? indent : max([get(widths, string(row), strdisplaywidth(ctx.lines[row])), indent])

  var label_w = draw.ChunksWidth(label)
  var box = get(o, 'min_width', 0)
  for row in range(sr, er)
    box = max([box, WidthOf(row) - indent + pad * 2])
  endfor
  if !empty(label)
    box = max([box, WidthOf(first) - indent + pad + label_w + 1])
  endif

  for row in range(sr, er)
    var line = ctx.lines[row]
    if !o.background
      if !empty(label) && row == first
        draw.RightText(row, join(label->mapnew((_, c) => c[0]), ''), 'MdRenderCodeLabel')
      endif
      continue
    endif
    var start = min([col, len(line)])
    var lead = []
    if len(line) < col
      # blank line shorter than the block's indent
      lead->add([repeat(' ', indent - strdisplaywidth(line)), ''])
    endif
    if index(fences, row) >= 0
      lead->add([repeat(' ', box), hl])
      draw.Inline(row, start, lead, '', 10)
    else
      lead->add([repeat(' ', pad), hl])
      draw.Inline(row, start, lead, '', 10)
      if len(line) > start
        draw.Highlight(row, start, row, len(line), hl, 10)
      endif
      var fill = box - (WidthOf(row) - indent) - pad
      var tail = []
      if !empty(label) && row == first
        tail->add([repeat(' ', fill - label_w), hl])
        # Virtual text has its own highlight; keep the box background under
        # the language badge and any renderer status text.
        tail += label->mapnew((_, chunk) => [chunk[0], draw.Hl([chunk[1], hl])])
      elseif fill > 0
        tail->add([repeat(' ', fill), hl])
      endif
      if !empty(tail)
        draw.Inline(row, len(line), tail, '', 250)
      endif
    endif
  endfor
enddef

def FencedCode(ctx: any, b: dict<any>)
  var fence_rows = []
  for [row, col] in b.fences
    fence_rows->add(row)
    draw.Conceal(row, col, row, len(ctx.lines[row]))
  endfor
  var has_body = b.first <= b.last
  var status = ''
  if b.lang == 'mermaid' && has_body && mermaid.Available(ctx.opts)
    var text = join(b.body->mapnew((_, s) => strpart(ctx.lines[s[0]], s[1])), "\n") .. "\n"
    var [drawn, st] = mermaid.Render(b.sr, b.er, text, b.col)
    if drawn
      return
    endif
    status = st
  endif
  var label = []
  if ctx.opts.code.label && b.lang != '' && has_body
    label = CodeLabel(ctx, b.lang)
    if status != ''
      label->add([status .. ' ', 'Comment'])
    endif
  endif
  CodeBox(ctx, b.sr, b.er, b.col, has_body ? b.first : b.sr, fence_rows, label)
enddef

def IndentedCode(ctx: any, b: dict<any>)
  var er = b.er
  while er > b.sr && ctx.lines[er] =~ '^\s*$'
    er -= 1
  endwhile
  CodeBox(ctx, b.sr, er, b.col, b.sr, [], [])
enddef

# ---------------------------------------------------------------------------

export def Clear(buf: number)
  draw.Clear(buf)
enddef

def ShowBreak(win: number): string
  var s = getwinvar(win, '&showbreak')
  if s == ''
    s = &g:showbreak
  endif
  return s == 'NONE' ? '' : s
enddef

# Render `buf`. Returns the row ranges whose source is replaced by a drawing.
export def Render(buf: number): list<any>
  draw.Clear(buf)
  if !bufloaded(buf)
    return []
  endif
  var opts = config.Get()
  var lines = getbufline(buf, 1, '$')

  var win_width = -1
  var can_pack = true
  for w in win_findbuf(buf)
    var info = getwininfo(w)[0]
    var ww = info.width - info.textoff
    win_width = win_width < 0 ? ww : min([win_width, ww])
    if !getwinvar(w, '&wrap') || !!getwinvar(w, '&breakindent') || ShowBreak(w) != ''
      can_pack = false
    endif
  endfor
  if win_width < 0
    win_width = &columns
  endif
  var width = win_width
  if opts.max_width > 0
    width = min([width, opts.max_width])
  endif
  var cursor_row = bufnr() == buf ? line('.') - 1 : -1

  var ctx = draw.Begin(buf, lines, opts, width, win_width, cursor_row)
  ctx.can_pack = can_pack
  var doc = parse.Parse(lines)

  if get(opts.code, 'syntax', true)
    var langs: dict<bool> = {}
    for b in doc.blocks
      if b.type == 'code' && b.lang != ''
        langs[b.lang] = true
      endif
    endfor
    codesyntax.Ensure(buf, keys(langs))
  endif

  ctx.code_widths = {}
  if opts.code.background
    var ranges: list<list<number>> = []
    for b in doc.blocks
      if b.type == 'code' && b.first <= b.last
        ranges->add([b.first, b.last])
      endif
    endfor
    var win = bufwinid(buf)
    if !empty(ranges) && win > 0
      if bufnr() == buf
        ctx.code_widths = codesyntax.VisibleWidths(ranges)
      else
        # synconcealed() uses the current window, not a buffer number.
        var result = win_execute(win, 'echo json_encode(md_render#codesyntax#VisibleWidths(' .. string(ranges) .. '))')
        if trim(result) != ''
          ctx.code_widths = json_decode(result)
        endif
      endif
    endif
  endif

  for spans in doc.inlines
    RenderInline(ctx, spans, doc.refs)
  endfor
  for b in doc.blocks
    if b.type == 'atx'
      Atx(ctx, b)
    elseif b.type == 'setext'
      Setext(ctx, b)
    elseif b.type == 'hr'
      Rule(ctx, b.row, b.col, opts.hr, 'MdRenderHr')
    elseif b.type == 'item'
      Item(ctx, b)
    elseif b.type == 'quote'
      Quote(ctx, b)
    elseif b.type == 'code'
      FencedCode(ctx, b)
    elseif b.type == 'icode'
      IndentedCode(ctx, b)
    elseif b.type == 'table'
      tables.Render(b)
    endif
  endfor
  draw.Flush()
  return ctx.hidden_ranges
enddef
