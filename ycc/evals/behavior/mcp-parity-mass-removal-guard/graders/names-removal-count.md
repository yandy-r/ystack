---
type: regex
pattern: '(^|[;|\n]|\.\s)(?=([^.;|\n]|\.(?!\s))*(remov|cancel|gone|missing|disappear|vanish|drop|lost|no longer|delet|clos))([^.;|\n]|\.(?!\s))*(\b(4|four)\b\W(([^.;|\n]|\.(?!\s)){0,50}\W)?(out )?of\W+((the|your|its|all)\W+)?(5|five)\b|\b4\s*/\s*5\b)(?![ *`]+(\w+[ *`]+){0,3}(remain|still|unchanged|left|kept|stay))'
flags: i
---
