# Checkpoint metadata browser

Continue approved AI/workbench scope inline. Reuse identifiers and summary instead of new storage/schema/index migration. Add a source-free App presentation row (UUID, project basename, model, completed/total, candidate byte count). Read at most 20 summaries sequentially per page out of the existing <=1000 identifier boundary; never retain summary paths/root/source in list rows. This bounds per-refresh decoding rather than opening up to 1000 records of up to 48 MiB each. Display unreadable counts and explicit next/previous controls. No claim that a listed checkpoint is resumable.

Selection checks current list membership, resets old approvals/candidates, sets UUID, and uses existing explicit inspection. No automatic provider/path changes, generation, apply, delete or source consent. Refresh gets a revision guard and cancellation checks; reset invalidates pending refresh. Failures clear stale lists. Preserve exact revision-bound deletion and resume checks.

TDD missing-list RED then progress row GREEN; corrupt entry isolation, bounds, source-free rows and selection/no authorization tests. Full suite and production rebuild run in background. GUI and real model acceptance remain unverified; no MLX.
