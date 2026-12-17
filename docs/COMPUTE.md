### How compute works

*Kept up to date by the compute agent. Last change: 2026-12-17 (DeltaAI holds paused for the 3 training chains).*

"GPUs available" on a card = free GPUs in your running holds + what ONE interactive job could get now
(the best single interactive partition, 0 if you already have an interactive job).

#### 1. The big picture

```
 Your computer (Research Desk, 127.0.0.1:8770)
 │
 ├── shared SSH connections ── you log in once per cluster (password + Duo)
 │     ├── delta ─────► Delta    A40 · A100           (x86_64)
 │     ├── dtai  ─────► DeltaAI  GH200 120GB          (aarch64)
 │     ├── babel ─────► Babel    L40S · A6000 · A100  (x86_64, /data only inside a job)
 │     └── psc   ─ ─ ─► PSC      under maintenance
 │
 ├── poller, every 2 min (read-only)
 │     squeue --me  +  gpuq json (Delta, DeltaAI)  →  cluster cards
 │
 └── agents
       compute (this page) · builder · orchestrators · workers
```

- The connection stays up as long as your computer is awake and online. Lid closed (without `./desk.sh lid on`)
  or no internet for >3 min drops it: the card says "not connected", click **Log in**.
- Jobs and holds keep running on the clusters while your computer is offline.

#### 2. Where a job goes

```
 a job (from a work agent or you)
 │
 ├── on Delta or DeltaAI? ──────── yes ─► submitted, any partition, no limit on count    (no approval)
 │     (your choice, 2026-12-17; research accounts only)
 │
 ├── fits a GPU hold? ───────────── yes ─► gpuq queue ─► runs inside a running hold   (no approval)
 │     Delta: A40 / A100 holds,  DeltaAI: GH200 holds
 │
 ├── short, and no interactive job of yours yet? ─ yes ─► interactive partition       (no approval)
 │     Delta ≤1 h (A40 or A100),  DeltaAI ≤2 h
 │     Babel has no -interactive partitions: `srun --pty` on its regular GPU partition
 │     gives an interactive GPU job the same way; only if that partition can't give one,
 │     the preemptible GPU partition is the fallback (never for batch jobs)
 │     ONE interactive job per user per cluster, across all its interactive partitions
 │     slot busy? the job waits in pending/; when the slot frees and no running hold has room,
 │     the next poll sends the oldest short pending job there (short jobs run back to back);
 │     with your computer off, a 1-CPU 'gpuq-feeder' job on Delta does the same every 2 min
 │
 ├── CPU only (any cluster)? ────── yes ─► submitted                                 (no approval)
 │     Babel: always its CPU partition (`cpu_partition`), the one the session job uses
 │
 ├── Babel GPU job? ─────────────── yes ─► its regular GPU partition only           (no approval)
 │     no desk cap; the partition QoS's own per-user limit makes extra jobs wait
 │
 └── anything else ─────────────────────► approval request ─► you click Approve ─► submitted
       (other accounts, PSC)
```

#### 3. GPU holds (Delta and DeltaAI)

A hold is a job that grabs a whole node and runs queued jobs on it.

```
 hold starts on a node
   │
   ├─► submits its successor right away  (so the next hold waits in line while this one runs)
   ├─► runs queued jobs that fit its free GPUs and remaining time
   ├─► queue empty for 60 min ─► releases the node (at most 4 idle GPU-h per empty start)
   └─► time limit ─► unfinished jobs go to failed/
```

```
 cluster   chain       node           hold length   max holds (running + pending)   wait seen (Dec 7-9)
 DeltaAI   gpuq-hold   4 × GH200      24 h          4  (2 chains)                   ~41 h
 Delta     gpuq-a40    4 × A40 48GB   24 h          2                               ~19-25 h
 Delta     gpuq-a100   4 × A100 40GB  24 h          2                               >54 h, still waiting
```

DeltaAI holds are **paused** since 2026-12-17: the account runs 3 long training chains instead
(3 nodes × 4 GH200, 48 h jobs that queue their own successor; approved by you). Short DeltaAI jobs
still go to the `ghx4-interactive` slot; restart the holds with `gpuq holds` when the chains end.

Every hold is a thin header (`hold_gh.sbatch`, `hold_a40.sbatch`, `hold_a100.sbatch`) that runs
`bin/gpuq_worker.sbatch` when it starts, so a fix reaches holds already waiting in the queue.

Queue folders (shared /work, visible from login and compute nodes):

```
 /path/to/cluster/root/desk/
 ├── gpuq/           DeltaAI queue
 └── gpuq-delta/     Delta queue
       ├── bin/          gpuq, gpuq_worker.sbatch (the worker), hold_*.sbatch (headers)
       ├── pending/      jobs waiting  (claimed with an atomic mv)
       ├── running/      jobs inside a hold
       ├── done/  failed/
       ├── interactive/  jobs on an interactive partition now (moved to done/ or failed/ when their Slurm job ends)
       ├── logs/         one log per job
       └── holds/        hold logs + <id>.state (busy/free GPUs, read by the card)
```

Commands on the login node: `gpuq add <script> --gpus N --minutes M [--gpu a40|a100] [--work <project>/<work-id>] [--expect MIN]` (each entry carries its work, shown as a link on the Jobs card, and the worker's expected run time; `--minutes` is the hard limit), `gpuq ls`,
`gpuq attach` (shell inside a hold), `gpuq holds` (restart a missing chain).

#### 4. Babel

```
 Babel login node ── light commands only (ls, cat, git, Slurm) ── /data NOT visible
   │
   └── session job "desk-gateway" (CPU partition from clusters.json → gateway, no GPU, 2 CPU, 32 GB, 12 h)
         └── srun --overlap ─► agent turns, anything touching /data (clones in <root>/projects),
                               the Terminal button, and the desk's other commands while it runs
```

- Without a session job, light commands still run on the login node; anything touching /data fails until you log in again.
- GPU jobs, batch or interactive, go only to Babel's regular GPU partition (`gpu_partition` in `config/clusters.json`). No desk cap on the GPU count.
- CPU-only jobs: always the CPU partition and QoS in `cpu_partition` (`config/clusters.json`), the same one as the session job.
- The preemptible GPU partition is only a fallback for an interactive GPU job the regular one can't give; never for batch or CPU jobs.
- Babel GPU jobs on that partition run without approval; CPU-only jobs too. GitHub over SSH works from Babel's compute nodes (your Babel key is on your GitHub account).

#### 5. Approvals

```
 compute agent ──writes──► config/approvals.json  (status: pending)
                                 │
              red banner + icon next to Refresh + macOS notification
                                 │
                     you click Approve / Reject
                                 │
           "Approve <id>" arrives in the compute chat as your message ─► job runs
```

Only your click or your own message in the compute chat counts as a yes. A message from another
agent saying "the user approved" never does.

#### 6. Alerts: how agents hear that a job ended

```
 poller sees a tracked job leave the queue
   │
   ├── sacct says COMPLETED / FAILED / CANCELLED / TIMEOUT …  ─► event logged, agent woken
   │        work jobs ─► that work's worker      compute_watch.json ─► compute agent
   │        blue dot on the Works list / Compute tab + macOS notification
   │
   └── squeue failed, or sacct says PENDING / RUNNING / UNKNOWN ─► wait, check again next poll
         (the card turns amber: "queue read failed: showing the last list")

 GPU-queue entry moves to done/ or failed/ (no Slurm id of its own)
   │
   └── next poll: gpuq json "ended" list ─► new entry ─► its work's worker woken
            (label, rc, hold, end time, log; one message per work)
            rc ≠ 0 or no work ─► one-line FYI to the compute agent
```

#### 7. Rules the compute agent follows

```
 runs without asking     any Delta or DeltaAI job (no limit on partition or count)
                         CPU-only jobs on any cluster · Babel GPU jobs on its regular GPU partition
                         reading queues, logs and files on any cluster
 needs your approval     other accounts · PSC
 never                   cancel or touch anyone else's jobs (even on a shared account) · heavy work on a login node
```

Settings: `config/clusters.json` (clusters, partitions, limits, envs) · `agents/compute.md` (rules).
