---
name: project-standards
description: Coding standards, layered architecture, development philosophy, and critical rules for Clubhouse 3 development. Use when planning features, writing code, reviewing solutions, making architectural decisions, or verifying UI changes.
---

# Clubhouse 3 - Project Standards

## Core Development Philosophy

Prioritize solutions with:
- Economy of motion and minimal effort
- Surgical precision - no unnecessary changes
- No moving parts or knobs to tweak
- Adherence to existing coding standards and best practices
- Reuse of already-installed gems, JS packages, UI helpers, and domain modules
- Latest versions of widely-adopted packages when new packages are needed (after user approval)

Before exploring code for a feature, look it up in `docs/FEATURES.md` (routes, owning classes, tables, tests, and verified traps) and check `CONTEXT.md` for canonical domain terminology. Update `docs/FEATURES.md` in the same commit whenever you move a route, owner, or test.

## Critical Rules

### Communication & Confidence Rules

| Rule | Description |
|------|-------------|
| **Concise communication** | Reply in a concise style. Avoid unnecessary repetition or filler |
| **Don't guess** | Don't guess at an answer or ambiguous requirement with low confidence — ask the user |
| **Fix the cause** | No workarounds that only paper over symptoms |
| **High confidence only** | Only propose solutions you have high confidence in |
| **Package installations** | Always confirm with user before installing new Ruby gems or JavaScript packages |

### Environment & Data Safety Rules

| Rule | Description |
|------|-------------|
| **Dev database is read-only** | `rangers` on `127.0.0.1` holds real member data: rows are read-only for agents (migrations are expected). Exercise write paths in the test DB only, and never set or change a password on a dev account (`GET /sign-in-as?callsign=<Callsign>` signs in without a password in development) |
| **Never source `env*.sh`** | `env*.sh` files at the repo root hold live production/staging credentials and must never be sourced |
| **Do not consult Clubhouse 2** | Clubhouse 2 (`../clubhouse2/`, `port/`) is retired history. Never read, search, list, or port from it; behavior comes from the request, this codebase, its tests, and `docs/FEATURES.md` |

### Ruby, Rails & ActiveRecord Rules

| Rule | Description |
|------|-------------|
| **File header & style** | Start new `.rb` files with `# frozen_string_literal: true` and a blank line. Use double-quoted strings and Ruby keyword punning (`func(name:)` instead of `func(name: name)`). Note: `bin/rubocop` checks layout only, so enforce these by hand |
| **Use ActiveRecord, not raw SQL** | Use ActiveRecord queries, scopes, and association `joins`/`where` instead of raw SQL strings or SQL joins |
| **Singular table names & `utf8mb4`** | Models use singular table names (`person`, `slot`, `role`). New tables automatically default to `utf8mb4` / `utf8mb4_unicode_ci` (`test/lib/table_charset_test.rb` fails on any other collation) |
| **Rails 8 strong parameters** | Use `params.expect(scope: [...])` for forms (`[[...]]` for nested lists of hashes — single brackets silently drop rows) and `params.expect(:key)` for single required params. Never use `params.require`. Use `scoped_params(:filter, ...)` only for optional GET filters, never on forms where an empty list clears data |
| **Present instant (`Current.time`)** | Read the present instant, year, and date from `Current.time`, `Current.year`, and `Current.today` — never `Time.zone.now` or `Date.today` — so Groundhog Day mode works everywhere. Do not thread fake clock parameters through modules that also read `Current` (`CONTEXT.md`) |
| **Year windows (`where_year`)** | Filter datetime columns by year via `Model.all.where_year(:column, year)` / `where_years` (called on a relation, not the class directly) — never `Time.zone.local(year)` ranges, which shift by an hour on dev machines outside `America/Phoenix` |
| **Render transient POST results at 422** | Results a GET cannot re-derive (export ledgers, maintenance run results) render their view from the POST with `status: :unprocessable_entity` — Turbo silently drops a 200 form response. Start the view with `<div data-controller="scroll-to-top" hidden></div>`; form re-renders with validation errors keep preserved scroll and must **not** have it. See `design-layouts` |

### Visual & Browser Verification Rules

| Rule | Description |
|------|-------------|
| **When browser inspection applies** | Apply live browser inspection when making or verifying visual UI/layout changes and browser automation tooling is available in the session. Do **not** abort backend tasks, code reviews, headless test runs, or browserless subagents when browser tooling is unavailable |
| **Inspect desktop, mobile & dark mode** | When verifying UI in the browser, sign in via `/sign-in-as?callsign=<Callsign>`, check both desktop (`>= 1024px`, `lg:`) and mobile (`< 1024px`) viewports (confirming viewport size after resizing), and verify dark mode by toggling **both** `data-theme="dark"` and the `.dark` class on `<html>` |

## Layered Architecture Placement

Place and evaluate code according to Clubhouse 3's established layers:

| Layer | Location | Responsibility |
|-------|----------|----------------|
| **Controllers** | `app/controllers/` | Thin HTTP/Turbo boundary: explicit authorization gate (`authorize_role`, `authorize_ability`, `authorize_status`/`deny_status`, `require_current_year_for`), `setup_year`, strong params, delegation to forms/`app/lib`/models, Turbo/HTML responses |
| **Form Objects** | `app/forms/` | Multi-field or multi-model input coercion, validation, filter parameter objects (`*FilterForm`), and form submission workflows |
| **Domain & Workflows** | `app/lib/` | Deep domain modules, business workflows, scheduling/capacity math (`Scheduling::*`), ticketing/TRS exports, dashboard tasks (`app/lib/dashboard_tasks/`), menus (`Menus`, `MenuBuilder`), and reports (`app/lib/reports/`). Thread viewed `year` as a plain Integer; read `Current.time` inline for the present instant |
| **Models** | `app/models/` | Persistence, associations, schema-backed validations/normalizations (`BLANK_WHEN_EMPTY_RICH_TEXT`), scopes (`where_year`), and single-record domain predicates/invariants |
| **Presentation** | `app/presenters/`, `app/helpers/` | View formatting, status vocabulary (`Person::StatusesHelper`), and UI component helpers (`app/helpers/ui_components/`). Keep ERB templates declarative and free of database queries |
| **Services & Jobs** | `app/services/`, `app/jobs/` | External/infrastructure services (`Alerts`, `Autocomplete`) and thin, idempotent `ApplicationJob` classes that take primitive IDs and delegate to `app/lib/` or models |

## Tech Stack & Verification Gates

| Component | Version / Details |
|-----------|-------------------|
| Ruby / Rails | Ruby 4.0 (pinned in `mise.toml`), Rails 8.1 |
| Database | MariaDB 12.3 (singular table names, `utf8mb4_unicode_ci`) |
| JavaScript | Stimulus.js, Turbo Frames/Streams; modern ES untranspiled via importmap |
| CSS & UI | Tailwind CSS 4, SASS, daisyUI 5 — see the `design-*` skills |
| Icons | FontAwesome v7.1 Free (`fa_icon`; regular style restricted to `lib/fontawesome/regular-icons.txt`) |
| Tests | Minitest (`bin/rails test`, `bin/rails test:system`); fixtures in `test/fixtures/*.yml` (run one `bin/rails test` at a time across worktrees) |
| Linters & Audits | `bin/rubocop` (Ruby layout only — **never** pass `.erb` paths to RuboCop; parse ERB with `bundle exec herb analyze app/views`), `ruby bin/css_lint.rb --strict`, `bin/brakeman`, `bin/importmap audit` |

## Related Skills

- **rails-reviewer** - Pre-commit Rails convention, layered-architecture, and code-simplification review
- **design-rules** - Critical design rules and approval workflows (outranks generic `impeccable` defaults)
- **design-foundations** - Semantic color tokens, typography scale, spacing, touch targets, dark mode
- **design-components** - UI component helpers (`ButtonHelper`, `ui_table`, `filter_bar`, `hero_panel`, etc.)
- **design-forms** - `AppFormBuilder` / `ui_form`, field types, validation, dynamic form controllers
- **design-layouts** - `lg:` responsive fold, page layout patterns 1–7, Turbo integration
- **design-content** - Terminology bans/exceptions, Title Case, status formatting, flash/confirm/error copy, dates & prices
- **menus** - Hash-based sidebar and mega-menu navigation system
- **impeccable** - Design critique, audit, and polish (subject to `DESIGN.md` and `design-*` rules)

For comprehensive API documentation, see `docs/DESIGN-GUIDE.md`, `docs/UI-COMPONENTS.md`, `docs/form_helper.md`, and `docs/MENUS.md`.
