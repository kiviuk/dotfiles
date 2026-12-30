; extends

; Expose designated initializer sides as assignment captures too.
(initializer_pair
  designator: (_) @assignment.lhs
  value: (_) @assignment.rhs) @assignment.inner @assignment.outer

; Treat each designated initializer entry like a parameter text object.
(initializer_list
  "," @parameter.outer
  .
  (initializer_pair) @parameter.inner @parameter.outer)

(initializer_list
  .
  (initializer_pair) @parameter.inner @parameter.outer
  .
  ","? @parameter.outer)
