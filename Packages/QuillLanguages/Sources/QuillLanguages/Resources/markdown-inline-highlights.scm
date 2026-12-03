;; From nvim-treesitter/nvim-treesitter
[
  (code_span)
  (link_title)
] @string
[
  (emphasis_delimiter)
  (code_span_delimiter)
] @punctuation.delimiter
(emphasis) @emphasis
(strong_emphasis) @strong

(strikethrough) @strikethrough
[
  (link_destination)
  (uri_autolink)
] @type
[
  (link_label)
  (link_text)
  (image_description)
] @variable
[
  (backslash_escape)
  (hard_line_break)
] @string
(image ["!" "[" "]" "(" ")"] @punctuation.delimiter)
(inline_link ["[" "]" "(" ")"] @punctuation.delimiter)
(shortcut_link ["[" "]"] @punctuation.delimiter)
; NOTE: extension not enabled by default
; (wiki_link ["[" "|" "]"] @punctuation.delimiter)
