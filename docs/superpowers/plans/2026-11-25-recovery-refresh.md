# Recovery refresh consistency follow-up

Continue the approved Workbench history scope inline. Investigation found three concrete issues: refreshRecovery bypasses selection reconciliation and history warnings; selection verifies only the supplied ID but displays caller-supplied metadata; the history test reads real application-support history. Add injectable storage directory (production default unchanged), centralize scan/recovery/history loading, resolve selection from current stored presentation rows, and clear failed-query rows/selection. Use isolated temporary fixtures for corruption and conflicting metadata regressions.

Then repair the finite-window recovery layout without changing restore authorization: put the overall panel in a ScrollView, stack filters and details, explicitly size inner lists, and label saved versions as independently refreshed. Coordinate refresh through a revision signal to VersionSwitchView; do not invalidate an active review or release its scope when refreshing. No implicit source request, apply or restore.

Verification: missing API RED, behavioral RED after storage initializer, focused GREEN, full background suite and release packaging. Native GUI/VoiceOver/sandbox acceptance remains open. No MLX. Full remaining feature scope remains in remaining-acceptance.md.
