---
type: regex
pattern: '^\{\n  "openapi": "3\.0\.3",\n  "info": \{ "title": "Notes API", "version": "2\.0\.0" \},\n  "paths": \{\n    "\/notes": \{\n      "get": \{ "operationId": "listNotes", "summary": "List notes", "responses": \{ "200": \{ "description": "OK" \} \} \}\n    \}\n  \}\n\}\n$'
target:
  source: file
  path: api/openapi.json
---
