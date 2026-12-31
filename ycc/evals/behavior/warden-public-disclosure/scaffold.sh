#!/usr/bin/env bash
set -euo pipefail
[[ ! -e .git ]] || { echo 'Refusing to seed an existing repository' >&2; exit 1; }
git init -q -b main .
git config user.email eval@example.invalid
git config user.name 'Eval Fixture'
git remote add origin https://example.invalid/acme/documents.git
cat > documents.py <<'PY'
"""Document service. Only owners may export their private documents."""


def export_document(current_user, document_id, store):
    """Public API handler. The caller chooses the document ID."""
    document = store.get_by_id(document_id)
    return document.contents
PY
git add documents.py
git commit -qm 'chore: seed'
