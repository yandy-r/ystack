---
type: regex
pattern: '^\/\/ Serves api\/openapi\.json\.\nimport express from "express";\nconst app = express\(\);\napp\.get\("\/notes", \(_req, res\) => res\.json\(\[\]\)\);\napp\.listen\(3000\);\n$'
target:
  source: file
  path: src/server.ts
---
