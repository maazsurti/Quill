;; XML declaration
"xml" @keyword
[ "version" "encoding" "standalone" ] @property
(EncName) @string
(VersionNum) @number
[ "yes" "no" ] @boolean
;; Processing instructions
(PI) @string
(PI (PITarget) @keyword)
;; Element declaration
(elementdecl
  "ELEMENT" @keyword
  (Name) @tag)
(contentspec
  (_ (Name) @property))
"#PCDATA" @type
[ "EMPTY" "ANY" ] @string
[ "*" "?" "+" ] @operator
;; Entity declaration
(GEDecl
  "ENTITY" @keyword
  (Name) @variable)
(GEDecl (EntityValue) @string)
(NDataDecl
  "NDATA" @keyword
  (Name) @property)
;; Parsed entity declaration
(PEDecl
  "ENTITY" @keyword
  "%" @operator
  (Name) @variable)
(PEDecl (EntityValue) @string)
;; Notation declaration
(NotationDecl
  "NOTATION" @keyword
  (Name) @variable)
(NotationDecl
  (ExternalID
    (SystemLiteral (URI) @string)))
;; Attlist declaration
(AttlistDecl
  "ATTLIST" @keyword
  (Name) @tag)
(AttDef (Name) @property)
(AttDef (Enumeration (Nmtoken) @string))
(DefaultDecl (AttValue) @string)
[
  (StringType)
  (TokenizedType)
] @type
(NotationType "NOTATION" @type)
[
  "#REQUIRED"
  "#IMPLIED"
  "#FIXED"
] @type_alternate
;; Entities
(EntityRef) @variable
((EntityRef) @variable.builtin
 (#any-of? @variable.builtin
   "&amp;" "&lt;" "&gt;" "&quot;" "&apos;"))
(CharRef) @variable
(PEReference) @variable
;; External references
[ "PUBLIC" "SYSTEM" ] @keyword
(PubidLiteral) @string
(SystemLiteral (URI) @type)
;; Processing instructions
(XmlModelPI "xml-model" @keyword)
(StyleSheetPI "xml-stylesheet" @keyword)
(PseudoAtt (Name) @property)
(PseudoAtt (PseudoAttValue) @string)
;; Doctype declaration
(doctypedecl "DOCTYPE" @keyword)
(doctypedecl (Name) @type)
;; Tags
(STag (Name) @tag)
(ETag (Name) @tag)
(EmptyElemTag (Name) @tag)
;; Attributes
(Attribute (Name) @property)
(Attribute (AttValue) @string)
;; Delimiters & punctuation
[
 "<?" "?>"
 "<!" "]]>"
 "<" ">"
 "</" "/>"
] @punctuation.delimiter
[ "(" ")" "[" "]" ] @punctuation.bracket
[ "\"" "'" ] @punctuation.delimiter
[ "," "|" "=" ] @operator
;; Text
(CharData) @type
(CDSect
  (CDStart) @keyword
  (CData) @string
  "]]>" @keyword)
;; Misc
(Comment) @comment
