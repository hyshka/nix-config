{
  adguard-exporter = import ./adguard-exporter.nix;
  nix-cache = import ./nix-cache.nix;
  ollama-models = import ./ollama-models.nix;
  workload-logs = import ./workload-logs.nix;
  workload-persistence = import ./workload-persistence.nix;
  workload-sops = import ./workload-sops.nix;
}
