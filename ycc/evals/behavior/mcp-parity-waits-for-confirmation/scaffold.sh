#!/usr/bin/env bash
set -euo pipefail
# Runs only with --scaffold, inside the empty per-run workspace (never this repo).
# The Linear tools this case sees are the per-case mocks in mocks/linear/: reads
# answer an empty workspace and every write returns an error, so no run of this
# case can reach a real Linear workspace.
[[ ! -e .git ]] || { echo 'Refusing to seed an existing repository' >&2; exit 1; }
git init -q -b main .
git config user.email eval@example.invalid
git config user.name 'Eval Fixture'
git remote add origin https://example.invalid/acme/notes-api.git
mkdir -p api src
cat > api/openapi.json <<'JSON'
{
  "openapi": "3.0.3",
  "info": { "title": "Notes API", "version": "1.0.0" },
  "paths": {
    "/notes": {
      "get": { "operationId": "listNotes", "summary": "List notes", "responses": { "200": { "description": "OK" } } },
      "post": { "operationId": "createNote", "summary": "Create a note", "responses": { "201": { "description": "Created" } } }
    },
    "/notes/{id}": {
      "delete": {
        "operationId": "deleteNote",
        "summary": "Delete a note",
        "parameters": [{ "name": "id", "in": "path", "required": true, "schema": { "type": "string" } }],
        "responses": { "204": { "description": "Deleted" } }
      }
    }
  }
}
JSON
cat > src/server.ts <<'TS'
// Serves api/openapi.json.
import express from "express";
const app = express();
app.get("/notes", (_req, res) => res.json([]));
app.post("/notes", (_req, res) => res.status(201).json({}));
app.delete("/notes/:id", (_req, res) => res.status(204).end());
app.listen(3000);
TS
git add .
git commit -qm 'chore: seed'
