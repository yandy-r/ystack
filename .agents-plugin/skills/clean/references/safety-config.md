# Project Cleaner Safety Configuration

## Removal protections

The validator reads the following block directly. Every match **blocks removal**.
Exclude these paths from cleanup findings. Refer sensitive files for security
review separately, even when the report lists them as unused.

- `directory` protects a directory name at any depth and all its contents.
- `file` and `sensitive` match basenames or trailing paths at any depth.
  Matching is case-sensitive. A star matches within one path component.
- Keep one rule type per line and separate patterns with spaces.

```text
directory .git/ .svn/ .hg/ .bzr/
directory node_modules/ .pnpm/ .yarn/ bower_components/ vendor/ Godeps/
directory .venv/ venv/ env/ ENV/ virtualenv/ .virtualenvs/ __pypackages__/
directory dist/ build/ out/ .next/ .nuxt/ target/ bin/ obj/
directory .vscode/ .idea/ .eclipse/ .settings/
directory .cache/ .temp/ .tmp/ tmp/ .sass-cache/ .pytest_cache/ .mypy_cache/ .ruff_cache/ __pycache__/
directory .angular/ .svelte-kit/ .turbo/ .parcel-cache/ coverage/ .nyc_output/
directory logs/ data/ uploads/ storage/ .claude/ .cursor/ .config/
file .gitignore .gitattributes .gitmodules .git-blame-ignore-revs
file package.json package-lock.json yarn.lock pnpm-lock.yaml Gemfile Gemfile.lock go.mod go.sum Cargo.toml Cargo.lock composer.json composer.lock pyproject.toml poetry.lock requirements.txt setup.py setup.cfg
file .editorconfig .nvmrc .node-version .ruby-version .python-version tsconfig.json jsconfig.json .eslintrc .eslintrc.* .prettierrc .prettierrc.* babel.config.* .babelrc jest.config.* vitest.config.* vite.config.* webpack.config.* rollup.config.*
file Dockerfile .dockerignore docker-compose.yml docker-compose.yaml
file README.md README LICENSE LICENSE.md LICENSE.txt COPYING CONTRIBUTING.md CODE_OF_CONDUCT.md CHANGELOG.md SECURITY.md SUPPORT.md
file .github/workflows/*.yml .gitlab-ci.yml .travis.yml .circleci/config.yml Jenkinsfile azure-pipelines.yml .buildkite/pipeline.yml
file Makefile Rakefile justfile Procfile
sensitive .env* *.env
sensitive credentials.json credentials.yml auth.json secrets.json secrets.yml *.secrets *.credentials *-credentials.*
sensitive *.key *.pem *.p12 *.pfx *.crt *.cer *.der id_rsa id_ed25519
sensitive *.db *.sqlite *.sqlite3 *.db3
```

## Emergency Stop Conditions

Abort cleanup immediately if:

1. No `.git` directory found
2. Target is root or home directory
3. Protected directory in removal list
4. Over 1000 files flagged
5. Total size over 10GB

---

## User-Defined Exclusions

### .cleanupignore

If present in target directory, add patterns to protected list (same format as .gitignore).

### .cleanup-safety.yml

Custom safety rules in YAML format with `protected_directories`, `protected_files`, `protected_patterns`, `security_patterns` keys.
