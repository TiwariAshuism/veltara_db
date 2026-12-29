# Invariants

- Commit records, search terms and relationship changes together when they share a transaction.
- Never acknowledge a failed commit as durable. Treat timeouts as uncertain.
- Publish file bytes before their references. Rollback can leave unreferenced bytes.
- Keep the source snapshot immutable through verification. Never delete a damaged source automatically.
- Do not report process termination tests as proof of power-loss resilience.
