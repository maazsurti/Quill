(comment) @comment

(property
  (key) @property)

(property
  (value) @string)

(value
  (escape) @string)

((index) @number
  (#match? @number "^[0-9]+$"))

((substitution
  (key) @variable.builtin)
  (#match? @variable.builtin "^[A-Z0-9_]+"))

(substitution
  (key) @function
  "::" @punctuation.special
  (secret) @string)

(property
  [
    "="
    ":"
  ] @operator)

[(substitution
  "=") @operator]

[
  "${"
  "}"
] @punctuation.special

[
  "["
  "]"
] @punctuation.bracket
