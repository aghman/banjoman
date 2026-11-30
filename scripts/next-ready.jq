[ .[]
  | select((.labels // []) | index($label))
  | select(((.labels // []) | index("needs:hardware")) | not)
]
| sort_by(.priority)
| .[0].id // empty
