(identifier) @variable

((identifier) @method
 )

[
  "alias"
  "and"
  "begin"
  "break"
  "case"
  "class"
  "def"
  "do"
  "else"
  "elsif"
  "end"
  "ensure"
  "for"
  "if"
  "in"
  "module"
  "next"
  "or"
  "rescue"
  "retry"
  "return"
  "then"
  "unless"
  "until"
  "when"
  "while"
  "yield"
] @keyword

((identifier) @keyword
 (#match? @keyword "^(private|protected|public)$"))

(constant) @constructor

; Function calls

"defined?" @method

(call
  method: [(identifier) (constant)] @method)

((identifier) @method
 (#eq? @method "require"))

; Function definitions

(alias (identifier) @method)
(setter (identifier) @method)
(method name: [(identifier) (constant)] @method)
(singleton_method name: [(identifier) (constant)] @method)

; Identifiers

[
  (class_variable)
  (instance_variable)
] @property

((identifier) @variable.builtin
 (#match? @variable.builtin "^__(FILE|LINE|ENCODING)__$"))

(file) @variable.builtin
(line) @variable.builtin
(encoding) @variable.builtin

(hash_splat_nil
  "**" @operator) @variable.builtin

((constant) @variable
 (#match? @variable "^[A-Z\\d_]+$"))

[
  (self)
  (super)
] @variable.builtin

(block_parameter (identifier) @parameter)
(block_parameters (identifier) @parameter)
(destructured_parameter (identifier) @parameter)
(hash_splat_parameter (identifier) @parameter)
(lambda_parameters (identifier) @parameter)
(method_parameters (identifier) @parameter)
(splat_parameter (identifier) @parameter)

(keyword_parameter name: (identifier) @parameter)
(optional_parameter name: (identifier) @parameter)

; Literals

[
  (string)
  (bare_string)
  (subshell)
  (heredoc_body)
  (heredoc_beginning)
] @string

[
  (simple_symbol)
  (delimited_symbol)
  (hash_key_symbol)
  (bare_symbol)
] @string

(regex) @string
(escape_sequence) @string

[
  (integer)
  (float)
] @number

[
  (nil)
  (true)
  (false)
] @variable.builtin

(interpolation
  "#{" @punctuation.special
  "}" @punctuation.special) @string

(comment) @comment

; Operators

[
"="
"=>"
"->"
] @operator

[
  ","
  ";"
  "."
] @punctuation.delimiter

[
  "("
  ")"
  "["
  "]"
  "{"
  "}"
  "%w("
  "%i("
] @punctuation.bracket
