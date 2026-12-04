# ADR 0001 — Record architecture decisions

- **Status:** Accepted
- **Date:** 2026-12

## Context
Shopora's DevOps migration touches many consequential choices (cluster type,
state backend, CI auth, S3 access, DB hosting, deploy model). Decisions made
only in conversation or buried in README prose get forgotten, re-litigated, or
misunderstood by the committee.

## Alternatives
- **A.** Keep decisions only as "talking points" in the README. Rejected: prose
  is easy to drift, hard to reference, and gives no structure for the
  *why* / *alternatives* / *consequences*.
- **B.** A single "decisions" document. Rejected: one growing file, no per-record
  history or numbering.
- **C.** ADRs — one short, immutable, numbered record per decision. Chosen.

## Decision
Adopt the lightweight ADR format (Michael Nygard style): one Markdown file per
decision, numbered `000N-slug.md`, with sections Status / Context /
Alternatives / Decision / Consequences. Records are immutable once accepted; a
superseded decision gets a new ADR that references the old one.

## Consequences
- Every choice is traceable and citable in the defense.
- Adds 6 small files to maintain — negligible cost.
- Forces us to state alternatives explicitly, which strengthens the reasoning.
