# Aesir - Ragnarok Online Server Emulator

[![](https://dcbadge.limes.pink/api/server/https://discord.gg/xGq832HYey)](https://discord.gg/xGq832HYey)

Aesir is an Elixir-based implementation of a Ragnarok Online server. It serves renewal and
pre-renewal from one build (chosen at boot with `AESIR_DB_MODE`), and its game mechanics
follow rAthena exactly in both modes: formulas and their integer rounding, cast timing
(renewal variable plus fixed time, classic variable time), multi-hit skills as one logical
attack with divisions, status effects at their damage stages, and equipment procs run by the
player who wears them.

## Project Structure

The project is organized into several applications within an umbrella structure, each responsible for a specific part of the server's functionality:

- `account_server`: Handles user login, account management, and authentication.
- `char_server`: Manages character data and related operations.
- `zone_server`: Responsible for in-game maps, NPCs, and general MMO mechanics.
- `commons`: Contains shared modules, utilities, and common dependencies used across the other server applications.

## Getting Started

### Prerequisites

- Elixir (version 1.20 or higher)
- Erlang/OTP

### Installation

1.  **Clone the repository:**

    ```bash
    git clone https://github.com/ygorcastor/aesir.git
    cd aesir
    ```

2.  **Fetch dependencies:**

    ```bash
    mix deps.get
    ```

3.  **Compile the project:**

    ```bash
    mix compile
    ```

### Running the Servers

```bash
# To start the Account Server
RELEASE_COOKIE=imthecookie iex --name account@127.0.0.1 -S mix aesir.account

# To start the Char Server
RELEASE_COOKIE=imthecookie iex --name char@127.0.0.1 -S mix aesir.char

# To start the Zone Server
RELEASE_COOKIE=imthecookie iex --name zone@127.0.0.1 -S mix aesir.zone
```

or use the `start_servers.sh` script.

### Optional metrics

Aesir sends metrics over OTLP/HTTP Protobuf. No game node opens a metrics port.
Leave `OTEL_EXPORTER_OTLP_ENDPOINT` unset to disable export.

```sh
docker compose --profile observability up -d collector prometheus grafana
export OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318
./start_servers.sh
```

Start fresh server processes with those variables, not an existing terminal session.
Open [Grafana](http://127.0.0.1:3000/d/aesir) (initial local login `admin` / `admin`).
After two 15-second intervals, check the heartbeat for each node. Try one wrong
password, then sign in and enter the world. Check **Entry outcomes since startup**
for a rejected login, a successful login and one `world_entry` success. Rates need
multiple samples. Sessions include players still loading. A stale or missing
heartbeat can mean a node stopped reporting, even if sessions are zero.

For managed collection, skip Compose and use your provider's HTTPS base URL
without `/v1/metrics`. Supply `OTEL_EXPORTER_OTLP_HEADERS` through your secret
manager in `key=value` format. Set `OTEL_METRIC_EXPORT_INTERVAL` in milliseconds
(default `15000`). Use `OTEL_SERVICE_NAME` to override `aesir` and
`OTEL_RESOURCE_ATTRIBUTES` for per-node overrides, for example
`service.instance.id=zone-2,aesir.role=zone`. By default Aesir uses the distributed
node name or, on an unnamed VM, `role@hostname`. Assign a stable, distinct ID to
each replica if several VMs share a role and hostname, or hostnames change on
restart. Otherwise their counters can collide or create new series on restart.
The script sets `AESIR_SERVER_ROLE` to `account`, `char` or `zone`; a shared VM
defaults to `combined`.

The bundled collector keeps only service name, instance ID, role, cluster
(`CLUSTER_ID`) and game mode (`AESIR_DB_MODE`) as resource labels. Configure
similar filtering at your receiver for direct managed exports. Aesir drops
undeclared measurement labels and groups unexpected values under `other` before
aggregation. Add new categories to `Aesir.Commons.Metrics`, never raw IDs.

### Diagnosing zone lag

Compare the same node and time range. Read p50, p95 and p99 with samples/s:
missing samples do not mean zero latency. Durations use the server clock only.

- **Input queue** ends when the session receives a packet. **Deferred input wait**
  covers combat deferral until replay, not network lag. Dropped inputs have no
  replay sample. **Packet handler** measures dispatch work by action family.
- **Timer lateness** measures overdue movement steps and auto-attacks before
  combat deferral. Scheduled attack and walk intervals are not lag.
- **Character save** includes the wait for any previous writer. Compare that
  wait with Ecto queue time, pending saves and oldest save age. A failed update
  is distinct from an interrupted writer.
- **Map recovery** runs from the first failure or lost unit to local activation.
  Initial starts and remote takeovers are not local recoveries. Check retries
  and running units when there are no recovery samples.

### Zone simulation

- **Broadcast fan-out duration** covers filtering, session lookup and dispatch,
  not spatial lookup or network delivery. **Recipients per broadcast** counts
  session sends after exclusions, including broadcasts that reach no sessions.
  Compare both with **Broadcasts/s** to separate larger audiences from more
  frequent broadcasts. Direct sends to one player are excluded.
- **Pathfinding duration** and **Pathfinding calls/s** cover unit path searches.
  `no_path` includes searches that exhaust the path window. Invalid endpoints
  and blocked goals are separate outcomes. A successful search can still exceed
  the walk distance limit.
- **Mob AI duration** and **Mob AI passes/s** separate the map's dispatch to
  nearby mobs (`mob_dispatch`) from each mob's per-player response (`mob_hard`)
  and periodic work (`mob_lazy`). Compare `mob_dispatch` and `mob_lazy` with
  **Timer lateness** to distinguish slow work from a late start. Only scheduled
  ticks on awake maps and mobs contribute lateness, not the scheduled interval.

### World snapshots and visibility

- **Initial snapshot duration** and **Initial snapshot bytes** measure the login
  burst at the connection, from the map-loaded acknowledgement through the
  queued spawn messages. Bytes count encoded Protobuf envelopes, even if a send
  fails. The window can include interleaved traffic. It excludes later updates,
  repeated acknowledgements, warps and client rendering time.
- **Nearby entities** samples each visibility refresh, not each player equally.
  It counts other players, mobs, companions, NPCs, shops, warps, ground items
  and skill groups in view. Compare it with fan-out when a crowded area slows.
- **Map flush duration** covers draining changes, building delta snapshots and
  dispatching chunks to player sessions. **Chunks per flush** counts all
  recipients' chunks. Observed maps can flush zero chunks; maps without
  observers skip this work. Compare duration with the active interval (100 ms
  by default), not the network latency.

### Network diagnostics

Compare native QUIC and browser WebTransport on the same node in Grafana.

- **Connection starts and stops/s** counts connection owner processes, not
  successful handshakes or unique players. Stops show the observed reason.
  A killed process can miss cleanup, so don't subtract these rates to infer
  open connections.
- **Network messages/s** and **Network payload bytes/s** count complete Protobuf
  envelopes decoded with a body (`in`) or accepted by the transport (`out`).
  They exclude framing, the client ID handshake and retransmissions. An accepted
  send doesn't confirm client delivery.
- **Network errors/s** separates malformed frames and envelopes, unsupported
  datagrams, stream open failures and refused writes. `send_queue_full` means
  the transport couldn't accept a write. Compare it with outbound volume and
  disconnects before attributing lag to the simulation.

### NPC scripts

- **NPC script wall time** includes dialog waits and scripted sleeps, not just
  CPU work. Compare player-attached callbacks with detached events separately.
  **NPC script samples/s** counts callbacks that ended, including cancellations
  and errors. A task killed at its deadline may have no duration sample.
- **NPC script errors/s** separates crashes from scripts that halted with an
  error. Normal script endings, cancelled dialogs and commands that report a
  failure but keep running are not errors here.
- **NPC script timeouts/s** distinguishes an idle dialog (`dialog_idle`), a
  session that never took ownership (`hold`) and an event that exceeded the
  dispatcher's deadline (`awaited_event`, including `OnInit`).
- **NPC event queue activity/s** shows busy players filling the first or last
  slot, drops when both are full, and releases for delayed execution. A released
  event can queue again, so these rates do not count unique events.

### Gameplay and economy

[Gameplay and economy](http://127.0.0.1:3000/d/aesir-gameplay) groups activity by
cluster and game mode. Rates are computed per node before summing. Totals combine
current counters since each node started, so they can fall after restarts.
MVP defeats are a separate category, not an extra kill. Captures and immediate
monster rebirths are excluded. EXP is
what players actually gained after tax, bonuses and caps, or lost on death.

**Combat hits** counts positive HP losses from an attacker, not attempted
attacks or animation strikes. **HP damage** excludes overkill. Both exclude
unsourced costs and damage between units controlled by the same player.
**Player kills** counts final blows attributed to players, including their
summons and Homunculi. Filter `target` to `player` for player-on-player kills.
Kills overlap the death and defeat counts; do not add them together.

Combat uses the target's location at settlement. An active castle siege takes
priority (`woe`). Outside a siege, opposing player-controlled sides count as
`pvp`, even without PvP scoring. Everything else counts as `pve`; check the
player death cause to distinguish self-inflicted and unattributed deaths.

**Party changes** counts persisted creations, joins, departures, kicks,
leadership changes and disbands. A leader leaving counts as one disband,
not a departure for each member. Rebuilding an existing party is not creation.

**Party invitations** counts offers delivered to the invitee's session and
what happened to them: accepted after joining, declined, cleared on warp or
logout, answered for a different party (`mismatched`), or `join_failed`.
Requests rejected before delivery are excluded. Compare invitations and joins
across the cluster: the invitee and the party owner can run on different nodes.
Membership alone does not mean players were active together.

**Guild changes** counts creations, joins, departures, expulsions and disbands.
A master leaving counts as one disband. **Guild invitations** follows delivered
invitations through acceptance, decline, clearing on departure or a failed join.
Unlike a party invitation, a reply naming another guild leaves the offer pending.

**Guild alliances** counts delivered requests, declines (including automatic
refusals), and alliances formed or broken. Each alliance counts once, not once
per guild. Switching to hostility or disbanding also breaks alliances.
**Guild levels gained** counts every level gained, even when one EXP contribution
advances several levels.

**War of Emperium** shows `1` when any reporting zone is in siege. Each node
records starts and ends independently, so the dashboard shows the highest
per-node transition rate and count, not a sum or an exact siege history.
**Emperium breaks** counts only claims accepted for the current live Emperium.
`captured` means the castle
changed hands in the running game, not that its asynchronous save finished.
`retained` means ownership did not change, even if the castle was unowned.

**WoE participants** sums local account counts across zones and shows the largest
number of distinct guilds on any one zone. This is a lower bound on cluster-wide
guilds because the same guild can be present on several nodes. Unguilded players
count only toward accounts. These are concurrent samples, not unique attendance
over the whole siege. Brief visits can fall between samples.

Zeny amounts and operation counts use the change in balance. Compare sources
and sinks for NPC shops, scripts (including service fees), skill casts,
refinement, death penalties and vending tax. Keep `admin` adjustments separate.
Direct trade volume counts both offers. Vending volume counts the buyer's
gross payment once per settled basket. Only the tax leaves circulation.
These counters describe observed activity, not a balance ledger or a measure
of inflation. No player, account, item, monster or map IDs are exported.

### QUIC server certificates

For local development and tests, leave both variables unset to use the bundled localhost
certificate. Its private key is public. Never deploy it.

In production, the account, character and zone servers read `/etc/aesir/fullchain.pem` and
`/etc/aesir/privkey.pem` by default. Change these paths in `config/runtime.exs` or override
individual paths at startup with `AESIR_QUIC_CERT_FILE` and `AESIR_QUIC_KEY_FILE`, respectively.

- Supply the server certificate first, followed by any intermediate certificates in issuer
  order. Omit the root. All three certificates must cover the same `server_name` configured
  in Lifthrasir, even if the servers have different IP addresses.
- Use a matching unencrypted PEM key (ECDSA P-256/P-384 or RSA of at least 2048 bits).
  Restrict access to the server account. Never put private keys in the repository or client.
- For a publicly trusted issuer, use `public_ca` in Lifthrasir. For a private issuer, use
  `private_ca` and distribute only the public CA certificate to clients over a trusted channel.

Production listeners refuse to start without both files. In all environments, configuring
one path disables the development default. Aesir checks the supplied chain and key before
listening; clients check the server name and trust anchor. Restart each server after renewal.

### Browser clients (WebTransport)

Browsers cannot open raw QUIC connections. Each server can also accept WebTransport over HTTP/3
on a second UDP port, with the same protocol and handlers. It is off by default, and the native
listeners do not change when it is on.

```sh
export AESIR_WEBTRANSPORT_PATH=/aesir
export AESIR_WEBTRANSPORT_ORIGINS=https://play.example.com
export ACCOUNT_WEBTRANSPORT_PORT=6901
export CHAR_WEBTRANSPORT_PORT=6122
export ZONE_WEBTRANSPORT_PORT=5122
```

- A server listens only if its own port variable is set. It then refuses to start without a path
  and at least one origin.
- `AESIR_WEBTRANSPORT_ORIGINS` is a comma-separated list. Write each origin exactly as the browser
  sends it: lowercase `scheme://host[:port]`, no trailing slash, no default port. Wildcards are
  refused. Requests from another origin, or without one, get 403. Other paths get 404.
- It binds `127.0.0.1`. Set `AESIR_WEBTRANSPORT_BIND_IP` to a local address, or `0.0.0.0`, to
  accept remote clients, and open the UDP ports in the firewall.
- It uses the [certificates above](#quic-server-certificates). Browsers accept a publicly trusted
  certificate for the host name. For local tests they also accept a pinned
  `serverCertificateHashes` entry, but only for an ECDSA P-256 certificate valid for at most 14
  days, so the bundled development certificate does not work.

The origin check stops other websites from using a visitor's browser. It does not authenticate
clients: a program can send any origin.

The login and character servers still advertise only the native ports of the next server. A browser
client must know the WebTransport ports of the character and zone servers itself.

## Testing

Run the test matrix serially from the umbrella root, without setting environment variables:

```bash
mix test.re                  # Renewal unit tests and doctests
mix test.integration.re      # Renewal integrations
mix test.pre_re              # Pre-renewal unit tests and doctests
mix test.integration.pre_re  # Pre-renewal integrations
```

These aliases select the mode before boot and override an inherited `AESIR_DB_MODE`.
Run each command separately because the game mode is cached for the node's lifetime.
`mix test` and `mix test.integration` still use `AESIR_DB_MODE`, defaulting to pre-renewal
when it is unset. Unit runs exclude integrations.

All aliases accept normal test arguments, for example:

```bash
mix test.pre_re apps/commons/test/aesir/commons/game_mode_test.exs --seed 0
```

To run tests for a specific application (e.g., `account_server`):

```bash
mix test apps/account_server
```

The full suite can be slow. For faster feedback, use [LaserBeamTia](https://hex.pm/packages/laser_beam_tia)
to run tests affected by your changes. For Renewal unit tests, run `mix test.tia.re --record`
once, then `mix test.tia.re` as you work.

## FAQ

**Q: Can I run my server with it?**

A: No, too early.

**Q: Is it compatible with rAthena DB?**

A: No, and will not be.

**Q: Which client version is supported?**

A: I'm working on my own client, so it's not compatible with the official Ragnarok client.

## Acknowledgents

[rAthena](https://github.com/rathena/rathena) - C/C++ Implementation of the Ragnarok Server  
[Openkore](https://github.com/OpenKore/openkore) - custom client and intelligent automated assistant for Ragnarok Online.
