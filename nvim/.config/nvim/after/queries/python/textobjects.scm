; extends

; Treat Python keyword arguments as assignments for vl/vr and a=/i=.
(keyword_argument
  name: (_) @assignment.lhs_complete
  value: (_) @assignment.rhs) @assignment.inner @assignment.outer

; Include the type annotation in the complete left-hand side of typed assignments.
(assignment
  left: (_) @assignment.lhs_complete
  type: (_) @assignment.lhs_complete
  right: (_)) @assignment.outer

(type_parameter
  "[" .
  (type) @parameter.inner @parameter.outer
  . ","? @parameter.outer)

(type_parameter
  "," @parameter.outer
  .
  (type) @parameter.inner @parameter.outer)
