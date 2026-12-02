vim9script
# md-render.vim: render markdown in the buffer, show the source in insert mode.

import autoload 'md_render/config.vim'
import autoload 'md_render/draw.vim'
import autoload 'md_render/render.vim'
import autoload 'md_render/highlights.vim'
import autoload 'md_render/mermaid.vim'
import autoload 'md_render/codesyntax.vim'

# Per-buffer state: {enabled, timer, ranges, inside}
var buffers: dict<dict<any>> = {}
var initialized = false

def State(buf: number): dict<any>
  return get(buffers, string(buf), {})
enddef

def Buf(buf: number): number
  return buf == 0 ? bufnr() : buf
enddef

def InInsert(): bool
  return mode() =~ '^[iR]'
enddef

# Apply (rendered) or relax (not rendered) the conceal options on every window showing `buf`.
def SetWindowOpts(buf: number, rendered: bool)
  for win in win_findbuf(buf)
    var saved = getwinvar(win, 'md_render_saved', {})
    if rendered
      if empty(saved)
        setwinvar(win, 'md_render_saved', {
          conceallevel: getwinvar(win, '&conceallevel'),
          concealcursor: getwinvar(win, '&concealcursor'),
        })
      endif
      setwinvar(win, '&conceallevel', 2)
      setwinvar(win, '&concealcursor', 'nvc')
    else
      # in insert mode show the raw source, even if the user normally conceals
      setwinvar(win, '&conceallevel', 0)
      if !empty(saved)
        setwinvar(win, '&concealcursor', saved.concealcursor)
      endif
    endif
  endfor
enddef

def RestoreWindowOpts(buf: number)
  for win in win_findbuf(buf)
    var saved = getwinvar(win, 'md_render_saved', {})
    if !empty(saved)
      setwinvar(win, '&conceallevel', saved.conceallevel)
      setwinvar(win, '&concealcursor', saved.concealcursor)
      setwinvar(win, 'md_render_saved', {})
    endif
  endfor
enddef

# Show the source (used while in insert mode).
def Hide(buf: number)
  render.Clear(buf)
  SetWindowOpts(buf, false)
enddef

# Index of the replaced range (wide table, diagram) the cursor is on, or -1.
def RangeAtCursor(buf: number): number
  var state = State(buf)
  if empty(state) || bufnr() != buf
    return -1
  endif
  var row = line('.') - 1
  var i = 0
  for r in state.ranges
    if row >= r.sr && row <= r.er
      return i
    endif
    i += 1
  endfor
  return -1
enddef

# Render the buffer, unless we are in insert mode.
def Show(buf: number)
  var state = State(buf)
  if empty(state) || !state.enabled || !bufloaded(buf)
    return
  endif
  if InInsert() && bufnr() == buf
    Hide(buf)
    return
  endif
  # Rendering measures syntax conceal at the level used for display.
  SetWindowOpts(buf, true)
  state.ranges = render.Render(buf)
  state.inside = RangeAtCursor(buf)
enddef

def Schedule(buf: number)
  var state = State(buf)
  if empty(state)
    return
  endif
  if state.timer > 0
    timer_stop(state.timer)
  endif
  state.timer = timer_start(config.Get().debounce, (_) => {
    state.timer = 0
    Show(buf)
  })
enddef

def Init()
  if initialized
    return
  endif
  initialized = true
  config.Get()
  highlights.Setup()
  augroup MdRenderGlobal
    autocmd!
    autocmd ColorScheme * md_render#OnColorScheme()
    autocmd VimResized * md_render#Refresh()
    autocmd WinResized * md_render#OnWinResized()
    # conceal matches are window-local: put them on windows that start showing a buffer
    autocmd BufWinEnter,WinEnter,BufEnter * md_render#OnWinEnter()
  augroup END
enddef

export def OnColorScheme()
  highlights.Setup()
  Refresh()
enddef

export def OnWinResized()
  for win in get(v:event, 'windows', [])
    Schedule(winbufnr(win))
  endfor
enddef

export def OnWinEnter()
  draw.CheckWin()
enddef

export def OnInsertEnter(buf: number)
  var state = State(buf)
  if !empty(state) && state.enabled
    Hide(buf)
  endif
enddef

export def OnInsertLeave(buf: number)
  Show(buf)
enddef

# Wide tables and diagrams replace their source; show it while the cursor is on them.
export def OnCursorMoved(buf: number)
  var state = State(buf)
  if !empty(state) && state.enabled && !empty(get(state, 'ranges', []))
    if RangeAtCursor(buf) != state.inside
      Show(buf)
    endif
  endif
enddef

# The syntax was (re)loaded, which drops the code block languages we included.
export def OnSyntax(buf: number)
  codesyntax.Reset(buf)
  Schedule(buf)
enddef

export def OnTextChanged(buf: number)
  Schedule(buf)
enddef

export def Attach(buf: number = 0)
  var b = Buf(buf)
  if has_key(buffers, string(b))
    return
  endif
  Init()
  buffers[string(b)] = {enabled: config.Get().enabled, timer: 0, ranges: [], inside: -1}
  autocmd_add([
    {group: 'MdRender', event: 'InsertEnter', bufnr: b, cmd: $'call md_render#OnInsertEnter({b})'},
    {group: 'MdRender', event: 'InsertLeave', bufnr: b, cmd: $'call md_render#OnInsertLeave({b})'},
    {group: 'MdRender', event: 'CursorMoved', bufnr: b, cmd: $'call md_render#OnCursorMoved({b})'},
    {group: 'MdRender', event: ['TextChanged', 'BufWinEnter'], bufnr: b, cmd: $'call md_render#OnTextChanged({b})'},
    {group: 'MdRender', event: 'Syntax', bufnr: b, cmd: $'call md_render#OnSyntax({b})'},
    {group: 'MdRender', event: ['BufWipeout', 'BufDelete', 'BufUnload'], bufnr: b, cmd: $'call md_render#Detach({b})'},
  ])
  Show(b)
enddef

export def Detach(buf: number = 0)
  var b = Buf(buf)
  var state = State(b)
  if empty(state)
    return
  endif
  if state.timer > 0
    timer_stop(state.timer)
  endif
  remove(buffers, string(b))
  autocmd_delete([{group: 'MdRender', bufnr: b}])
  render.Clear(b)
  RestoreWindowOpts(b)
  draw.Forget(b)
enddef

export def Enable(buf: number = 0)
  var b = Buf(buf)
  if !has_key(buffers, string(b))
    Attach(b)
  endif
  buffers[string(b)].enabled = true
  Show(b)
enddef

export def Disable(buf: number = 0)
  var b = Buf(buf)
  var state = State(b)
  if empty(state)
    return
  endif
  state.enabled = false
  render.Clear(b)
  RestoreWindowOpts(b)
enddef

export def Toggle(buf: number = 0)
  var b = Buf(buf)
  var state = State(b)
  if !empty(state) && state.enabled
    Disable(b)
  else
    Enable(b)
  endif
enddef

export def IsEnabled(buf: number = 0): bool
  var state = State(Buf(buf))
  return !empty(state) && state.enabled
enddef

# Re-render every attached buffer (e.g. after a config or colorscheme change).
export def Refresh()
  for b in keys(buffers)
    Show(str2nr(b))
  endfor
enddef

# Configure from Vim9 or legacy script: md_render#Setup({max_width: 80}).
# Options given here win over g:md_render.
export def Setup(opts: dict<any> = {})
  g:md_render = config.DeepExtend(deepcopy(get(g:, 'md_render', {})), opts)
  config.Set()
  mermaid.ClearCache()
  if initialized
    highlights.Setup()
  endif
  # attach to buffers of the configured filetypes that are already open
  var fts = config.Get().filetypes
  for info in getbufinfo({bufloaded: 1})
    if index(fts, getbufvar(info.bufnr, '&filetype')) >= 0
      Attach(info.bufnr)
    endif
  endfor
  Refresh()
enddef

export def Preview()
  mermaid.Preview(config.Get())
enddef

export def Command(arg: string)
  var action = arg == '' ? 'toggle' : arg
  if action == 'enable'
    Enable()
  elseif action == 'disable'
    Disable()
  elseif action == 'toggle'
    Toggle()
  elseif action == 'refresh'
    Refresh()
  elseif action == 'preview'
    Preview()
  else
    echohl ErrorMsg | echo 'MdRender: unknown action ' .. action | echohl None
  endif
enddef

export def Complete(lead: string, cmdline: string, pos: number): list<string>
  return ['toggle', 'enable', 'disable', 'refresh', 'preview']->filter((_, v) => v =~ '^' .. lead)
enddef
