# Nexus Admin Console

This is a separate internal web console starter.

Before starting the backend, set a strong server-side environment variable:

Windows CMD:
`set NEXUS_ADMIN_KEY=replace-with-a-long-random-secret`

PowerShell:
`$env:NEXUS_ADMIN_KEY="replace-with-a-long-random-secret"`

Then open `admin_console/index.html`, enter the backend address and the same key.

The current console is deliberately metadata-only:
- user/family lookup
- plan
- role
- currency
- statement import status
- operational counts

It does not expose household transaction descriptions or financial values.
Production should replace this bootstrap key with staff authentication + roles + audit logging.
