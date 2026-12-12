// Build-time configuration. scripts/build-watch.sh replaces this file (in a temp
// copy, never in the repo) to bake in the Phase 0 server URL. Not a secret.
module BuildConfig {
    const DEFAULT_SERVER_URL = "";
    // Simulator screen tour (AGENTFLOW_TOUR=1 build-watch.sh ...). Never on hardware.
    const TOUR = false;
    // Simulator layout gallery (AGENTFLOW_GALLERY=1) and ad script (AGENTFLOW_AD=1). Never on hardware.
    const GALLERY = false;
    const AD = false;
}
