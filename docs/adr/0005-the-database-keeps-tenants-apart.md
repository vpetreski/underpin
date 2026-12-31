# 0005 The database keeps agencies apart

**Status:** accepted, December 2026

## Context

Many agencies share one database. One forgotten `where` shows the clients of one to another.

## Decision

Row-level security in PostgreSQL, forced, and an application role that owns no table. The agency is set for one transaction and is gone with it. A query without an agency finds nothing. There is one method that opens such a transaction, `Access::Tenancy.within`.

## What else was possible

**A default scope in the models.** It is forgotten in raw SQL, in a console and in a report, and `unscoped` is one word.

**A database for each agency.** The strongest wall. With hundreds of agencies every migration becomes a project.

## What it costs

- Every access needs a transaction, reading too.
- Rails remembers answers to a query by its text, and the text does not name the agency. So the memory is emptied when the agency changes. A test holds that.
- The comparison of old and new counts over all agencies. Its table has no agency and holds only numbers.
