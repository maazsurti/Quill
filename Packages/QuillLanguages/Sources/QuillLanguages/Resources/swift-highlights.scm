; Declarations before general identifier patterns
(import_declaration (identifier) @plain)

(class_declaration name: (type_identifier) @type.declaration)

(protocol_declaration name: (type_identifier) @type.declaration)

(typealias_declaration name: (type_identifier) @type.declaration)

(associatedtype_declaration name: (type_identifier) @type.declaration)

(modifiers (attribute "@" @attribute (user_type (type_identifier) @attribute)))

(property_declaration name: (pattern (simple_identifier) @declaration.other))

(parameter name: (simple_identifier) @declaration.other)

(parameter external_name: (simple_identifier) @declaration.other)

[
  "."
  ";"
  ":"
  ","
] @punctuation.delimiter

[
  "("
  ")"
  "["
  "]"
  "{"
  "}"
] @punctuation.bracket

; Identifiers
(type_identifier) @type

[
  (self_expression)
  (super_expression)
] @variable.builtin

; Declarations
[
  "func"
  "deinit"
] @keyword.function

[
  (visibility_modifier)
  (member_modifier)
  (function_modifier)
  (property_modifier)
  (property_behavior_modifier)
  (ownership_modifier)
  (parameter_modifier)
  (inheritance_modifier)
  (mutation_modifier)
] @keyword

(simple_identifier) @variable

(function_declaration
  (simple_identifier) @function)

(protocol_function_declaration
  name: (simple_identifier) @function)

(init_declaration
  "init" @constructor)

(type_parameter
  (type_identifier) @parameter)

(inheritance_constraint
  (identifier
    (simple_identifier) @parameter))

(equality_constraint
  (identifier
    (simple_identifier) @parameter))

[
  "protocol"
  "extension"
  "indirect"
  "nonisolated"
  "override"
  "convenience"
  "required"
  "some"
  "any"
  "weak"
  "unowned"
  "didSet"
  "willSet"
  "subscript"
  "let"
  "var"
  (throws)
  (where_keyword)
  (getter_specifier)
  (setter_specifier)
  (modify_specifier)
  (else)
  (as_operator)
] @keyword

[
  "enum"
  "struct"
  "class"
  "actor"
  "typealias"
] @keyword

(associatedtype_declaration
  "associatedtype" @keyword)

(consume_expression
  [
    "consume"
    "copy"
  ] @keyword)

(discard_statement
  "discard" @keyword)

(macro_declaration
  "macro" @keyword)

(operator_declaration
  [
    "prefix"
    "infix"
    "postfix"
  ] @keyword
  "operator" @keyword)

(precedence_group_declaration
  "precedencegroup" @keyword)

[
  "is"
  "yield"
  "each"
] @keyword

[
  "async"
  "await"
] @keyword

(unsafe_expression
  "unsafe" @keyword)

(shebang_line) @keyword

(protocol_property_declaration
  (pattern
    (simple_identifier) @property))

(navigation_expression
  (navigation_suffix
    (simple_identifier) @property))

(value_argument
  name: (value_argument_label
    (simple_identifier) @property))

(import_declaration
  "import" @keyword)

(enum_entry
  "case" @keyword)

; Function calls
(call_expression
  (simple_identifier) @function) ; foo()

((call_expression
  (simple_identifier) @keyword)
  (#match? @keyword "^defer$"))

(call_expression
  ; foo.bar.baz(): highlight the baz()
  (navigation_expression
    (navigation_suffix
      (simple_identifier) @function)))

(call_expression
  (prefix_expression
    (simple_identifier) @function)) ; .foo()

((navigation_expression
  (simple_identifier) @type) ; SomeType.method(): highlight SomeType as a type
  (#match? @type "^[A-Z]"))

(directive) @preprocessor

; See https://docs.swift.org/swift-book/documentation/the-swift-programming-language/lexicalstructure/#Keywords-and-Punctuation
[
  (diagnostic)
  (availability_condition)
  (playground_literal)
  (key_path_string_expression)
  (selector_expression)
  (external_macro_definition)
] @function

(special_literal) @keyword

; Statements
(for_statement
  "for" @keyword)

(for_statement
  "in" @keyword)

[
  "while"
  "repeat"
  "continue"
  "break"
] @keyword

(guard_statement
  "guard" @keyword)

(if_statement
  "if" @keyword)

(switch_statement
  "switch" @keyword)

(switch_entry
  "case" @keyword)

(switch_entry
  "fallthrough" @keyword)

(switch_entry
  (default_keyword) @keyword)

"return" @keyword.return

(ternary_expression
  [
    "?"
    ":"
  ] @operator)

[
  (try_operator)
  "do"
  (throw_keyword)
  (catch_keyword)
] @keyword

(statement_label) @variable

; Comments
((comment) @comment.doc
  (#match? @comment.doc "^///[^/]"))

((comment) @comment.doc
  (#match? @comment.doc "^///$"))

((comment) @comment.doc
  (#match? @comment.doc "^//!"))

((multiline_comment) @comment.doc
  (#match? @comment.doc "^/[*][*][^*].*[*]/$"))

((comment) @mark
  (#match? @mark "^// *(MARK|TODO|FIXME):"))

[
  (comment)
  (multiline_comment)
] @comment @spell

; String literals
(line_str_text) @string

(str_escaped_char) @string

(multi_line_str_text) @string

(raw_str_part) @string

(raw_str_end_part) @string

(line_string_literal
  [
    "\\("
    ")"
  ] @punctuation.special)

(multi_line_string_literal
  [
    "\\("
    ")"
  ] @punctuation.special)

(raw_str_interpolation
  [
    (raw_str_interpolation_start)
    ")"
  ] @punctuation.special)

[
  "\""
  "\"\"\""
] @string

; Lambda literals
(lambda_literal
  "in" @keyword)

; Basic literals
[
  (integer_literal)
  (hex_literal)
  (oct_literal)
  (bin_literal)
] @number

(real_literal) @float

(boolean_literal) @boolean

(nil_literal) @keyword

(wildcard_pattern) @string

; Regex literals
(regex_literal) @string

; Operators
(custom_operator) @operator

[
  "+"
  "-"
  "*"
  "/"
  "%"
  "="
  "+="
  "-="
  "*="
  "/="
  "<"
  ">"
  "<<"
  ">>"
  "<="
  ">="
  "++"
  "--"
  "^"
  "&"
  "&&"
  "|"
  "||"
  "~"
  "%="
  "!="
  "!=="
  "=="
  "==="
  "?"
  "??"
  "->"
  "..<"
  "..."
  (bang)
] @operator

(type_arguments
  [
    "<"
    ">"
  ] @punctuation.bracket)
