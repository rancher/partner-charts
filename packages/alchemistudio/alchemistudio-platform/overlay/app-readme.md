# AlchemiStudio Platform

The **AlchemiStudio AI platform** (Copilot, Codesk, Console, Compute, Craft and the Admin Cockpit) for SUSE Rancher and SUSE AI Factory. PostgreSQL, Redis, object storage and Keycloak are included, or use your own.

**Before you install:** install the **AlchemiStudio Operator** chart first, once per cluster. Enter your email there: it fetches the image pull secret and a 15-day trial license. You also need a domain, a wildcard TLS certificate for it and an admin email. For the daily disk backups, set a backup target in Longhorn. In **Helm Options**, set the timeout to `1800` seconds. This version is a new install: AlchemiStudio 1.x data is not migrated. Questions: support@alchemistudio.ai
