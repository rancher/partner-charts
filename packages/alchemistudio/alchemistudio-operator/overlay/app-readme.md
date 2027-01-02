# AlchemiStudio Operator

The cluster-wide controller for the **AlchemiStudio AI platform**. Install it **once per cluster**, then install one **AlchemiStudio Platform** chart per namespace.

## What it does
- Installs the Platform CRDs and runs the operator that deploys and upgrades the AlchemiStudio app tier.
- Sets up the databases, runs schema migrations (with a backup first), and runs backup and home-disk jobs.
- Includes the **activation** step: enter your email and the chart fetches a registry pull secret and a license. No credentials are baked into the chart.

## Before you install
- Kubernetes >= 1.27 (RKE2 is the tested target).
- Install it in its own namespace, `alchemistudio-operator` by default. The platform chart reads the pull secret and license from there.
- Fresh installs only: AlchemiStudio 1.1.x installs are not migrated.

Next step: install **AlchemiStudio Platform** in the namespace of your choice.
