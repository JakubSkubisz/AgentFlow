# ADR 0002 — Start Phase 1 before Track A is complete (user-approved exception)

- Status: accepted (approved by the user, 2026-12-11)
- Context: Phase 0's milestone is native capture on a supported watch (Track A),
  which is blocked until a Forerunner 570/970 is acquired. Track B (FR265 push-to-talk
  + iPhone mic) is verified on hardware: watch → phone → HTTPS → STT → watch, 9/10
  phrases, WER 2.5 %, ~0.9 s server time; security checks 20/20
  (docs/TECHNICAL_VALIDATION.md B0–B2, S1, T1–T2).
- Decision: begin Phase 1 (native Garmin app foundation, the nine screens) on the
  FR265 + iPhone setup. The app abstracts the microphone source so native capture
  can be added when Track A hardware arrives.
- Constraints kept:
  - Track A remains open and must still be validated on hardware.
  - Screens 5–8 (agent, task status, approval, completion) show clearly labelled
    preview data until Phase 3–4 provide real agents. Nothing there is "validated".
  - The probes stay as Phase 0 test tools; the product app is `garmin/agentflow`.
- Consequences: Phase 1 work may need adjustment once native capture timing and
  memory are measured on a supported watch.
