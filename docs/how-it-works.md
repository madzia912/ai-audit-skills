# How the skills work

Each skill runs a small read-only shell script (`scripts/quickscan.sh`) against your project, then your AI assistant opens the files it points to and explains what is real and what is a false alarm.

- The scripts only read files. They never change your project.
- Security runs `npm audit`, which sends package names (not your code) to the npm registry.
- The output lists leads, not proven problems. The assistant checks each one.
- These are quick checks: no severity ratings, no report, no fix prompts. The full versions at https://magdalenafurman.com add those.

Use only on projects you own or have permission to examine. Use at your own risk; see the licence.
