vim9script
# Tests: vim -N -u NONE -i NONE --not-a-term -S tests/run.vim  (from the plugin root)
# or ./tests/run.sh. Results are written to tests/results.txt; Vim exits non-zero on failure.

set nocompatible encoding=utf-8
set columns=80 lines=40
syntax on
filetype plugin on

const root = expand('<sfile>:p:h:h')
&runtimepath = root .. ',' .. &runtimepath
g:md_render = {mermaid: {command: [root .. '/tests/fake-mermaid.sh']}}
runtime plugin/md_render.vim

import './screen.vim'

var failures: list<string> = []
var checks = 0

def Check(name: string, cond: bool)
  checks += 1
  if !cond
    failures->add(name)
  endif
enddef

def Props(buf: number = 0): list<dict<any>>
  var b = buf == 0 ? bufnr() : buf
  var out = []
  for l in range(1, line('$', bufwinid(b)))
    out += prop_list(l, {bufnr: b})
  endfor
  return out
enddef

def HasText(text: string): bool
  return !empty(Props()->filter((_, p) => stridx(get(p, 'text', ''), text) >= 0))
enddef

def ScreenHas(text: string): bool
  return !empty(screen.Lines()->filter((_, l) => stridx(l, text) >= 0))
enddef

def Conceals(): number
  var m = get(w:, 'md_render_matches', {})
  var n = 0
  for id in get(m, 'ids', [])
    var match = getmatches()->filter((_, x) => x.id == id)
    if !empty(match)
      n += len(keys(match[0])->filter((_, k) => k =~ '^pos'))
    endif
  endfor
  return n
enddef

# Wait (processing timers and jobs) until `Cond` holds.
def WaitFor(Cond: func(): bool, ms: number = 3000): bool
  var start = reltime()
  while !Cond()
    if reltimefloat(reltime(start)) * 1000 > ms
      return false
    endif
    sleep 20m
  endwhile
  return true
enddef

def NewBuf(lines: list<string>)
  enew!
  setline(1, lines)
  cursor(1, 1)
  setlocal filetype=markdown
enddef

# --------------------------------------------------------------------------
# the basics

NewBuf([
  '# Title',
  '',
  '- item with `code` and **bold** and [a link](https://example.com)',
  '  - [ ] todo',
  '  - [x] done',
  '',
  '> quote',
  '',
  '---',
  '',
  '```lua',
  'print(1)',
  '```',
  '',
  '| a | b |',
  '|---|---|',
  '| **bold** | 2 |',
  '',
  '> [!NOTE]',
  '> callout',
])

var icons = {headings: '◉', bullet: '●', nested: '○', unchecked: '☐', checked: '☑'}
Check('renders text properties', len(Props()) > 0)
Check('conceals syntax', Conceals() > 0)
Check('heading icon', HasText(icons.headings))
Check('bullet icon', HasText(icons.bullet))
Check('unchecked icon', HasText(icons.unchecked))
Check('checked icon', HasText(icons.checked))
Check('code label', HasText(' lua '))
Check('hr', HasText('───'))
Check('quote bar', HasText('▎'))
# column 1 is as wide as the visible "bold" (4), not the raw "**bold**" (8)
Check('table delimiter sized to visible text', HasText('├──────┼───┤'))
Check('table top border', HasText('┌──────┬───┐'))
Check('callout title', HasText('Note'))
Check('conceallevel set', &conceallevel == 2)

var shown = screen.Lines()
Check('screen: heading', shown[0] =~ '^◉ Title')
Check('screen: bullet, code, bold and link text', shown[2] =~ '^● item with code and bold and a link$')
Check('screen: nested task', shown[3] =~ '^  ☐ todo')
Check('screen: table row', ScreenHas('│ bold │ 2 │'))
Check('screen: callout', ScreenHas('▎ ⓘ Note'))

# entering insert mode shows the source
doautocmd <nomodeline> InsertEnter
Check('insert clears properties', len(Props()) == 0)
Check('insert clears conceals', Conceals() == 0)
Check('insert conceallevel 0', &conceallevel == 0)

doautocmd <nomodeline> InsertLeave
Check('leave re-renders', len(Props()) > 0)
Check('leave conceallevel 2', &conceallevel == 2)

MdRender disable
Check('disable clears', len(Props()) == 0 && Conceals() == 0)
Check('disable restores conceallevel', &conceallevel == 0)

MdRender enable
Check('enable renders', len(Props()) > 0)

# editing re-renders (debounced)
setline(1, '## Second')
doautocmd <nomodeline> TextChanged
Check('text change re-renders', WaitFor(() => HasText('○')))

# a split window gets the conceal matches too
split
Check('split window conceals', WaitFor(() => Conceals() > 0, 500))
close

# --------------------------------------------------------------------------
# inline details

NewBuf([
  'a *em* b _em_ c ***both*** d ~~gone~~ e \*not\* f &amp; g',
  'snake_case_word and 2 * 3 * 4 stay',
  '<https://example.com> and ![alt](img.png) and [ref][r] and [r]',
  '',
  '[r]: https://example.com',
])
shown = screen.Lines()
Check('emphasis delimiters hidden', shown[0] == 'a em b em c both d gone e *not* f & g')
Check('intraword underscores kept', shown[1] == 'snake_case_word and 2 * 3 * 4 stay')
Check('autolink, image and reference links', shown[2] == 'https://example.com and alt and ref and r')

# --------------------------------------------------------------------------
# a table wider than the window is redrawn with wrapped cells

NewBuf([
  'intro',
  '',
  '| Name | Description |',
  '|---|---|',
  '| x | ' .. repeat('some long **prose** in a cell ', 12) .. '|',
  '',
  'outro',
])

def WideDrawn(): bool
  return ScreenHas('│ Name │ Description') && ScreenHas('│ x    │ some long prose in a cell')
enddef

Check('wide table drawn wrapped', WideDrawn())
Check('wide table hides the source', !ScreenHas('|---|'))
Check('wide table cells fit the window', screen.Lines()->filter((_, l) => l =~ '^│')->len() > 4)

# cursor onto the table shows its source
cursor(5, 1)
doautocmd <nomodeline> CursorMoved
Check('cursor on wide table reveals source', ScreenHas('| Name | Description |') && !WideDrawn())
cursor(7, 1)
doautocmd <nomodeline> CursorMoved
Check('cursor leaving wide table draws it again', WideDrawn())

# without 'wrap' the drawing hangs off the row above as virtual lines
setlocal nowrap
doautocmd <nomodeline> TextChanged
Check('nowrap: wide table drawn', WaitFor(() => WideDrawn(), 500))
setlocal wrap

# a table wider than half the window still renders aligned in place
# (the delimiter row used to count twice towards the wrap width)
var cols = &columns
NewBuf([
  'intro',
  '| a | ' .. repeat('b', float2nr(cols * 0.6) - 8) .. ' |',
  '|---|' .. repeat('-', float2nr(cols * 0.6) - 6) .. '|',
  '| 1 | 2 |',
  'outro',
])
Check('table wider than half the window stays aligned', ScreenHas('│ 1 │ 2 ') && ScreenHas('├───┼'))

# --------------------------------------------------------------------------
# mermaid blocks are replaced by the renderer's output once it arrives

NewBuf([
  'intro', '', '```mermaid', 'graph LR', '  A --> B', '```', '', '```mermaid', 'fail', '```', '', 'outro',
])
Check('mermaid shows pending status', HasText('rendering'))
Check('mermaid diagram replaces block', WaitFor(() => ScreenHas('│ A ├────►│ B │') && HasText('error')))
Check('mermaid source hidden', !ScreenHas('graph LR'))
cursor(4, 1)
doautocmd <nomodeline> CursorMoved
Check('cursor on mermaid block reveals source', ScreenHas('graph LR'))

# :MdRender preview opens the diagram under the cursor in a popup
cursor(5, 1)
MdRender preview
var popups = popup_list()
Check('preview opens a popup', len(popups) == 1)
if len(popups) == 1
  var text = getbufline(winbufnr(popups[0]), 1, '$')
  Check('preview shows the diagram', !empty(text) && stridx(text[0], '┌───┐') >= 0)
  Check('preview does not wrap', !popup_getoptions(popups[0]).wrap)
  popup_close(popups[0])
endif

# --------------------------------------------------------------------------
# code blocks are highlighted with their language's syntax

NewBuf(['```lua', 'local x = 1', '```', '', '~~~py', 'def f(): pass', '~~~', '', '```js', 'const y = 2', '```', '', '```nosuchlang', 'local z', '```'])
def SynAt(lnum: number, col: number): string
  return synstack(lnum, col)->mapnew((_, id) => synIDattr(id, 'name'))->join(',')
enddef
Check('lua block uses lua syntax', WaitFor(() => SynAt(2, 1) =~ 'lua', 500))
Check('py alias uses python syntax', SynAt(6, 1) =~ 'python')
Check('js alias uses javascript syntax', SynAt(10, 1) =~ 'javaScript')
Check('unknown language left alone', SynAt(14, 1) !~ 'mdRenderCode')
setlocal syntax=OFF
setlocal syntax=markdown
Check('syntax reload brings it back', WaitFor(() => SynAt(2, 1) =~ 'lua', 500))

# A code language label must not cut a gap out of the code box.
set termguicolors
highlight MdRenderCode guibg=#303030 ctermbg=236
highlight MdRenderCodeLabel guifg=#ffcc66 guibg=#000000 ctermfg=220 ctermbg=16
doautocmd <nomodeline> ColorScheme
NewBuf(['```json', '{', '  "sasl": true', '}', '```'])
var label_props = prop_list(2)->filter((_, p) => get(p, 'text', '') == ' json ')
Check('code label stays visible', len(label_props) == 1 && ScreenHas('json'))
if len(label_props) == 1
  var label_hl = hlget(prop_type_get(label_props[0].type).highlight, true)[0]
  Check('code label keeps its foreground', get(label_hl, 'guifg', '') == '#ffcc66')
  Check('code label shares the box background', get(label_hl, 'guibg', '') == '#303030' && get(label_hl, 'ctermbg', '') == '236')
endif

# Verify the actual rightmost gray cell, not just the virtual padding width.
g:vim_json_conceal = 1
NewBuf(['```json', '{', '  "tls": true,', '  "ca_file": "/tmp/証明書.pem"', '}', '```'])
for label in [true, false]
  md_render#Setup({code: {label: label}})
  normal! ggzt
  redraw!
  var gray = screenattr(1, 2)
  var edge = max(range(1, &columns)->filter((_, c) => screenattr(1, c) == gray))
  Check($'concealed JSON keeps a rectangular box (label={label})',
    gray != 0 && edge >= 30 && screenattr(3, edge) == gray && screenattr(4, edge) == gray
      && screenattr(3, edge + 1) != gray && screenattr(4, edge + 1) != gray)
  Check($'JSON quotes stay concealed (label={label})', ScreenHas('ca_file: /tmp/証明書.pem'))
endfor
unlet g:vim_json_conceal

# --------------------------------------------------------------------------
# real insert mode, options from md_render#Setup()

NewBuf(['# Title', '', '---', '', 'text'])
feedkeys("Gox\<Esc>", 'xt')
Check('real insert/leave re-renders', WaitFor(() => HasText('◉') && getline(6) == 'x', 500))

md_render#Setup({max_width: 40, icons: {headings: ['H1']}})
Check('setup: icon option', WaitFor(() => ScreenHas('H1 Title'), 500))
Check('setup: max_width caps rules', ScreenHas(repeat('─', 40)) && !ScreenHas(repeat('─', 41)))
md_render#Setup({tables: false})
Check('setup: options accumulate', g:md_render.max_width == 40 && !g:md_render.tables)

# --------------------------------------------------------------------------

var report = failures->mapnew((_, f) => '  FAIL: ' .. f)
report->add(empty(failures) ? $'ok ({checks} checks)' : $'{len(failures)} of {checks} checks failed')
var errors = v:errors + split(execute('messages'), "\n")->filter((_, m) => m =~ '^E\d\+\|Error')
report += errors->mapnew((_, e) => '  ' .. e)
writefile(report, root .. '/tests/results.txt')
if empty(failures) && empty(errors)
  qall!
endif
cquit!
