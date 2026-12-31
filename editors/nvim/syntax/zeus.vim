" Colors before the language server gives its own, and without it.
if exists("b:current_syntax")
  finish
endif

syn case match
syn iskeyword @,48-57,_,?,!

syn keyword zeusKeyword def end return if elsif else unless while for in break next let const
syn keyword zeusKeyword struct enum arena import export extern do match case when self parallel gpu
syn keyword zeusKeyword try begin catch finally rescue throw fn and or not
syn match zeusKeyword /\<pure\ze\s\+\%(def\|export\)\>/
syn match zeusKeyword /^keep\ze\s\+\h\w*?\?\s*[:=]/
syn keyword zeusConstant true false nil
syn keyword zeusTodo contained TODO FIXME

syn match zeusFunction "\%(\<def\s\+\)\@<=\h\w*[?!]\?"
syn match zeusType "\<\u\w*\>"
syn match zeusField "@\h\w*"
syn match zeusNumber "\<\d[0-9_]*\%(\.\d[0-9_]*\)\?\%([eE][-+]\?\d\+\)\?\>"
syn match zeusNumber "\<0x[0-9a-fA-F_]\+\>"
syn match zeusNumber "\<0b[01_]\+\>"

syn region zeusString start=+"+ skip=+\\.+ end=+"+ contains=zeusEscape,zeusCode,@Spell
syn match zeusEscape "\\." contained
syn region zeusCode matchgroup=zeusEscape start="#{" end="}" contained contains=TOP,zeusTodo
syn match zeusComment "#.*$" contains=zeusTodo,@Spell

hi def link zeusKeyword Keyword
hi def link zeusConstant Constant
hi def link zeusTodo Todo
hi def link zeusFunction Function
hi def link zeusType Type
hi def link zeusField Identifier
hi def link zeusNumber Number
hi def link zeusString String
hi def link zeusEscape Special
hi def link zeusComment Comment

let b:current_syntax = "zeus"
