;; XML declaration

(XMLDecl "xml" @keyword)

(XMLDecl [ "version" "encoding" "standalone" ] @property)

(XMLDecl (EncName) @string)

(XMLDecl (VersionNum) @number)

(XMLDecl [ "yes" "no" ] @boolean)

;; Processing instructions

(PI) @string

(PI (PITarget) @keyword)

;; Element declaration

(elementdecl
  "ELEMENT" @keyword
  (Name) @keyword)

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
  (Name) @keyword)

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

(STag (Name) @keyword)

(ETag (Name) @keyword)

(EmptyElemTag (Name) @keyword)

;; Attributes

(Attribute (Name) @property)

(Attribute (AttValue) @string)

;; Text

(CharData) @type

(CDSect
  (CDStart) @keyword
  (CData) @string
  "]]>" @keyword)

;; Delimiters & punctuation

[
 "<?" "?>"
 "<!" "]]>"
 "<" ">"
 "</" "/>"
] @punctuation.delimiter

[
  "(" ")"
  "[" "]"
] @punctuation.bracket

[ "\"" "'" ] @punctuation.delimiter

[ "," "|" "=" ] @operator

;; Misc

[ "INCLUDE" "IGNORE" ] @keyword

(Comment) @comment

(ERROR) @comment
