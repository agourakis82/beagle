# Retired `slurm-pilot/k8s` CronJob Manifests

These legacy CronJob manifests have been archived so `kubectl apply -f k8s/` does not accidentally resurrect superseded workloads:

- `reaper-keeper.yaml` -> replaced by daemon supervision in `slurm-pilot/clusterops-health-watch.yaml` (`Step 8`)
- `slurm-sweep-watch.yaml` and `slurm-sweep-watch-script.yaml` -> superseded by `CronJob/clusterops-health-watch` in `slurm-pilot/clusterops-health-watch.yaml`
