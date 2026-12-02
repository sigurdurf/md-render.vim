vim9script
# Syntax highlighting inside fenced code blocks.
#
# Vim's markdown syntax only highlights the languages listed in
# g:markdown_fenced_languages. This includes the syntax file of every language
# used in the buffer on demand, the same way markdown.vim does it.

# Fence names that differ from Vim's syntax file name.
const ALIASES = {
  js: 'javascript', mjs: 'javascript', cjs: 'javascript', node: 'javascript',
  jsx: 'javascriptreact', ts: 'typescript', tsx: 'typescriptreact',
  py: 'python', python3: 'python', py3: 'python', rb: 'ruby',
  sh: 'sh', bash: 'sh', shell: 'sh', shellsession: 'sh', console: 'sh', ksh: 'sh',
  zsh: 'zsh', fish: 'fish', ps1: 'ps1', powershell: 'ps1', pwsh: 'ps1',
  yml: 'yaml', rs: 'rust', golang: 'go', kt: 'kotlin', kts: 'kotlin',
  'c++': 'cpp', cc: 'cpp', cxx: 'cpp', hpp: 'cpp', h: 'c', 'objective-c': 'objc', objectivec: 'objc',
  cs: 'cs', csharp: 'cs', 'c#': 'cs', fs: 'fsharp', 'f#': 'fsharp',
  viml: 'vim', vimscript: 'vim', vim9: 'vim', el: 'lisp', elisp: 'lisp', clj: 'clojure',
  ex: 'elixir', exs: 'elixir', erl: 'erlang', hs: 'haskell', ml: 'ocaml',
  tf: 'terraform', hcl: 'hcl', docker: 'dockerfile', containerfile: 'dockerfile',
  make: 'make', makefile: 'make', mk: 'make', cmake: 'cmake',
  jsonc: 'json', json5: 'json', html5: 'html', htm: 'html', xhtml: 'html', svg: 'xml',
  scss: 'scss', sass: 'sass', less: 'less', styl: 'stylus',
  md: '', markdown: '', mermaid: '', text: '', txt: '', plain: '', plaintext: '', diff: 'diff', patch: 'diff',
  ini: 'dosini', toml: 'toml', conf: 'conf', nginx: 'nginx', sql: 'sql', psql: 'sql', pgsql: 'sql',
  tex: 'tex', latex: 'tex', proto: 'proto', protobuf: 'proto', gql: 'graphql',
}

def SyntaxFor(lang: string): string
  var name = tolower(lang)
  var ft = get(ALIASES, name, name)
  if ft == '' || ft !~ '^[a-z0-9_]\+$'
    return ''
  endif
  return empty(globpath(&runtimepath, 'syntax/' .. ft .. '.vim')) ? '' : ft
enddef

# Make sure the code blocks of `langs` (fence names) in `buf` are highlighted.
export def Ensure(buf: number, langs: list<string>)
  var win = bufwinid(buf)
  if win < 0 || getbufvar(buf, '&syntax') == '' || !exists('g:syntax_on')
    return
  endif
  var done: dict<any> = getbufvar(buf, 'md_render_code_syntax', {})
  var fenced = get(g:, 'markdown_fenced_languages', [])
  var cmds: list<string> = []
  for lang in langs
    if has_key(done, lang)
      continue
    endif
    done[lang] = true
    var ft = SyntaxFor(lang)
    # languages in g:markdown_fenced_languages are handled by markdown.vim already
    if ft == '' || index(fenced, lang) >= 0 || index(fenced, ft) >= 0
      continue
    endif
    var cluster = '@mdRenderCode_' .. ft
    if !has_key(done, cluster)
      done[cluster] = true
      cmds += [
        'let b:md_render_saved_syntax = get(b:, "current_syntax", "")',
        'unlet! b:current_syntax',
        'syntax include ' .. cluster .. ' syntax/' .. ft .. '.vim',
        'let b:current_syntax = b:md_render_saved_syntax',
        'unlet b:md_render_saved_syntax',
        'syntax case match',
      ]
    endif
    var name = escape(lang, '\/.*$^~[]"')
    for fence in ['`\{3,\}', '\~\{3,\}']
      cmds->add('syntax region mdRenderCode_' .. ft .. ' matchgroup=markdownCodeDelimiter'
        .. ' start="^\s*\z(' .. fence .. '\)\s*\%({.\{-}\.\)\=' .. name .. '}\=\S\@!.*$"'
        .. ' end="^\s*\z1\ze\s*$" keepend contains=' .. cluster)
    endfor
  endfor
  setbufvar(buf, 'md_render_code_syntax', done)
  if !empty(cmds)
    win_execute(win, cmds->mapnew((_, c) => 'legacy ' .. c), 'silent!')
  endif
enddef

# Measure source after Vim's syntax conceal, including one replacement per
# concealed region. This runs in a window showing the buffer at conceallevel 2.
export def VisibleWidths(ranges: list<list<number>>): dict<number>
  var widths: dict<number> = {}
  if &l:syntax == ''
    return widths
  endif
  for [first, last] in ranges
    for row in range(first, last)
      var visible = ''
      var col = 1
      var region = -1
      for ch in split(getline(row + 1), '\zs')
        var conceal = synconcealed(row + 1, col)
        if !conceal[0]
          visible ..= ch
          region = -1
        elseif conceal[2] != region
          visible ..= conceal[1]
          region = conceal[2]
        endif
        col += strlen(ch)
      endfor
      widths[string(row)] = strdisplaywidth(visible)
    endfor
  endfor
  return widths
enddef

# The buffer's syntax was (re)loaded: our includes are gone.
export def Reset(buf: number)
  setbufvar(buf, 'md_render_code_syntax', {})
enddef
