# Rules learnt

For anyone building or running this kind of system: the general rules behind every fix in this guide, one line each with its reason, so you avoid the problems before you meet them.

Each rule came from a real problem. The symptoms and their fixes are on [Troubleshooting](50-troubleshoot.md).

<a id="servers"></a>
## Servers and hosters

<a id="rule-effective-state"></a>
- **Verify the effective state, never only the written config.** Why: an earlier line elsewhere can win (sshd takes
  the first value it reads), so the file says one thing and the service does another.

<a id="rule-installer-defaults"></a>
- **Do not assume a third-party installer's defaults; read them at run time.** Why: an installer update can change
  the service user, and a config it cannot read stops the service.

<a id="rule-identify-listener"></a>
- **A post-check must identify what serves a port, not only that something listens.** Why: a web server that came
  with the OS image passes a "port is open" check as if it were Xray.

<a id="rule-clean-image"></a>
- **Order clean OS images only.** Why: preinstalled services hold the ports and settings you need.

<a id="rule-memory-available"></a>
- **Judge memory by "available", not "free"; compare two snapshots days apart before calling it a leak.** Why: Linux
  keeps disk cache and hands it back on demand.

<a id="rule-measure-early"></a>
- **Install measurement before you need the numbers.** Why: interface counters reset at every reboot; daily traffic
  history exists only if something kept it.

<a id="rule-cache-age"></a>
- **Show the age of a cache next to any count taken from it.** Why: a fresh server's stale package lists report
  "0 upgrades" while a dozen are pending.

<a id="rule-check-route"></a>
- **Check which route your traffic takes before any server step.** Why: a corporate VPN or a running tunnel can carry
  it, so the server sees another address and some downloads fail.

<a id="rule-own-connection"></a>
- **Before changing a server, connect through another server or with the VPN off.** Why: restarting the service your
  own session runs through cuts the session mid-change.

<a id="rule-hoster-evidence"></a>
- **Before choosing a hoster, want positive results from inside on a home line and on mobile, not one line only.**
  Why: results differ by access network.

<a id="rule-official-endpoints"></a>
- **Take test files from the hoster's official [looking-glass page](80-terms.md#t-looking-glass); check content type and size, not only the status.**
  Why: a guessed address can answer "success" with a small HTML page.

<a id="rule-claims-are-leads"></a>
- **Treat a support chatbot's answer as a lead; open every cited link.** Why: it can cite pages that do not exist or
  sit on a misspelled domain.

<a id="rule-two-hosters"></a>
- **Keep two servers at two hosters, and give every client links to both.** Why: one server can stop serving for
  reasons outside your control while the other keeps working.

<a id="camouflage"></a>
## Camouflage site

<a id="rule-relay-test"></a>
- **"Xray active, no errors" does not mean it serves: test the relay (a plain TLS visit to the port) and the
  [camouflage site](80-terms.md#t-camouflage-site) from the server.** Why: [Reality](80-terms.md#t-reality) contacts the camouflage site for every connection; when the server
  cannot reach it, every handshake hangs while everything looks healthy.

<a id="rule-robust-camouflage"></a>
- **Prefer a [self-steal-like](80-terms.md#t-self-steal-like) camouflage site: a one-page site on its owner's own domain.** Why: a busy real site or
  another customer's server may ban or lose the stream of connections it receives.

<a id="rule-no-load-through-camouflage"></a>
- **Run no load tests through a production server's camouflage; prefer fewer, longer connections.** Why: every test
  connection is also a connection to someone else's site, which may then ban the server.

<a id="rule-dead-camouflage"></a>
- **Fix a dead camouflage at once.** Why: a port that accepts TCP and never answers TLS is itself an anomaly a
  censor's probe can see.

<a id="rule-camouflage-on-server"></a>
- **An own camouflage site must run on the VPN server itself.** Why: on another machine its name and the server's
  address do not match, and you have one more machine to maintain.

<a id="rule-one-variable"></a>
- **Change one variable at a time once something passed.** Why: two changes at once (a new camouflage pick and new
  keys) leave you unable to tell which one broke it.

<a id="rule-watch-server-side"></a>
- **While testing client settings, watch the server side at the same moment.** Why: a flaky camouflage makes every
  client setting look broken.

<a id="clients"></a>
## Clients and checks from the computer

<a id="rule-one-client"></a>
- **Run one VPN client at a time.** Why: each owns routes, DNS and the system proxy, and two fight over them.

<a id="rule-tun-on"></a>
- **Keep [TUN](80-terms.md#t-tun) on in the client.** Why: with TUN off and no [system proxy](80-terms.md#t-system-proxy) the client works but browsers go direct.

<a id="rule-wait-after-switch"></a>
- **Wait 10 seconds after any switch before judging.** Why: routes and DNS settle only after a few seconds.

<a id="rule-real-address"></a>
- **To see your real address while a TUN is up, bind the request to the physical interface.** Why: otherwise the
  request goes into the tunnel too.

<a id="rule-dns-through-tunnel"></a>
- **A client configuration is safe only when DNS is caught and sent through the tunnel; check which resolver the
  outside world sees.** Why: "the website sees the VPN address" proves nothing about DNS.

<a id="rule-exact-client-version"></a>
- **Test the exact client the real device runs against the exact server version.** Why: a server update can break a
  client without any error on the server.

<a id="rule-server-vs-network"></a>
- **Separate "the server accepts it" from "the network lets it through", and keep a tool for the second.** Why: the
  first can be tested anywhere; the second only from inside the restrictive network.

<a id="rule-two-networks"></a>
- **Never judge "the internet" by one provider's endpoint: probe at least two networks, and say which failed.** Why:
  a network may block one CDN at times while everything else works.

<a id="rule-transport-outcome"></a>
- **Classify a site by the transport outcome, not by the HTTP status.** Why: any HTTP answer means it was reached;
  filtering shows as a timeout or a reset.

<a id="rule-control-sites"></a>
- **Know your control sites; drop those with failure modes of their own.** Why: a site with an untrusted certificate
  authority fails everywhere and looks like a block.

<a id="rule-large-download"></a>
- **Measure capacity with a large download.** Why: small downloads are dominated by set-up time and read far lower.

<a id="rule-managed-computer"></a>
- **Never defeat a managed computer's security controls; manage servers from a personal device.** Why: stopping them
  can cut all network access and breaks the owner's rules.

<a id="routers"></a>
## Travel routers

<a id="rule-storage-ready"></a>
- **After a flash, wait until the router marks its
  [settings storage ready](80-terms.md#t-settings-storage-ready) before changing anything, and prove each
  change survived a reboot.** Why: settings written earlier are discarded after an unclean start.

<a id="rule-check-plugs"></a>
- **When a connection drops, check the plugs first.** Why: a pulled cable looks like every other fault.

<a id="rule-chain-behind-home-router"></a>
- **Behind an existing home router, chain the travel router to one of its LAN sockets.** Why: the provider's line
  may let only one registered device through ([line tied to one device](80-terms.md#t-providers-line-tied-to-one-device)).

<a id="rule-connection-not-ping"></a>
- **Judge reachability by a real connection, not by ping.** Why: providers often ignore ping.

<a id="rule-one-client-entry"></a>
- **Keep exactly one Wi-Fi client entry per router, whoever made it.** Why: one radio follows one channel; two entries
  break both links.

<a id="rule-routers-apart"></a>
- **In repeater use, keep the two routers 1-2 m apart.** Why: a signal that is too strong (around -25 dBm) gives a
  poor link.

<a id="rule-list-everything"></a>
- **A status check lists everything of a kind, not only what the script itself made.** Why: an entry made another
  way (for example in the web page) is otherwise invisible.

<a id="rule-offline-proven"></a>
- **Resolve add-on packages against the router's real base system, and prove "offline" with the network switched
  off.** Why: resolving elsewhere pulls in conflicting packages, and an install that quietly fetches is not offline.

<a id="rule-walk-as-reader"></a>
- **Walk a guide as its reader, on the hardware and network they will actually have.** Why: assumptions about the
  stock firmware, the address range and the internet break on the real unit.

<a id="rule-detach-before-reload"></a>
- **Run an action that reloads a device's network detached on that device, then reconnect.** Why: the connection you
  sent it over drops.

<a id="rule-give-state-back"></a>
- **Whatever borrows state (a [MAC address](80-terms.md#t-mac-address), a setting) gives it back on every exit path.** Why: an interrupted run
  otherwise leaves two devices clashing.

<a id="rule-hardware-fallback"></a>
- **Plan hardware with a fallback for the variant actually on sale, and order early from two or three sellers.** Why:
  the preferred variant may not be available, and deliveries slip.

<a id="rule-buy-checks"></a>
- **Buy only with protected delivery and inspection at pickup; ask for photos that can be checked (the label, the
  stock admin menu, a sealed box).** Why: listings mislabel condition, specifications and region.

<a id="scripts"></a>
## Scripts and testing

<a id="rule-negative-tests"></a>
- **A negative test must remove every other way to succeed.** Why: a "password login is off" test that still offers
  the key passes for the wrong reason.

<a id="rule-empty-output-fails"></a>
- **A check that reads empty output must fail, not pass.** Why: a tool that printed nothing proves nothing.

<a id="rule-test-perfect-case"></a>
- **Test the perfect case and the "nothing found" path too.** Why: tools such as `grep` exit with an error when they
  find nothing, which breaks a clean run.

<a id="rule-second-run"></a>
- **Test the second run, not only the first success.** Why: a repeat must change nothing; a repeat that reloads the
  network or duplicates entries breaks a working device.

<a id="rule-independent-review"></a>
- **Before a run on hardware, have the scripts read by someone who did not write them.** Why: tests written with the
  code share its blind spots.

<a id="rule-reask-unclear"></a>
- **An unclear or empty answer gets the question again, never a silent default.** Why: a typo read as "no" or an
  early Enter read as "empty" silently changes what runs.

<a id="rule-tools-off-terminal"></a>
- **Tools run from an interactive script must not read its terminal.** Why: they swallow answers typed ahead and
  flood the log with progress bars.

<a id="rule-prompts-to-terminal"></a>
- **Nothing that may prompt runs in the background; a function whose output is captured prints its prompt to the
  terminal.** Why: the prompt is otherwise unanswerable, or captured with the answer.

<a id="rule-show-progress"></a>
- **Anything that runs longer than a few seconds shows a line on screen before it starts.** Why: silence looks like a
  hang, and people stop a working run.

<a id="rule-whole-verdict"></a>
- **Act on the whole verdict, not on its first word.** Why: "ONLINE, but 2 client entries" still needs a repair.

<a id="rule-producer-total"></a>
- **Count from the producer's own total, not by scanning text it may repeat.** Why: a report that prints each warning
  twice doubles a line count.

<a id="rule-job-result-line"></a>
- **Report a job by its result line, not by the last line of a log that several jobs share.** Why: another job's
  line can look like a broken run.

<a id="rule-separator"></a>
- **Use a non-whitespace separator when a field may be empty; report disk space as used blocks.** Why: whitespace
  separators merge empty fields; nominal file sizes do not match what the disk holds.

<a id="rule-parse-whole-command"></a>
- **Parse process lists by the whole command, not by a column.** Why: a path with a space is cut, and the process is
  missed.

<a id="rule-reuse-proven-parse"></a>
- **Reuse a parse that is proven instead of writing it again, and test the rollback path on purpose.** Why: the same
  mistake comes back in a rewrite, and an untested rollback may not work.

<a id="rule-exact-undo"></a>
- **A temporary change records what it changed, so that undoing it is exact; re-check old helpers when the order of
  steps changes.** Why: an undo that guesses leaves ports open or removes too much.

<a id="rule-tee-wait"></a>
- **A script that logs through `tee` waits for it before exiting.** Why: over SSH the session closes first and the
  result line is lost.

<a id="rule-finish-without-connection"></a>
- **A script that restarts the service the operator's connection may run through finishes without that connection.**
  Why: the hang-up otherwise stops it half-way, with no proof and no rollback.

<a id="rule-check-tool-exists"></a>
- **Never hide errors around a security step; check the tool exists.** Why: a missing `stty` hidden behind `2>/dev/null`
  leaves typed passwords visible.

<a id="rule-errors-in-evidence-path"></a>
- **Never swallow errors in the path that writes evidence.** Why: a silent failure there leaves no record at all.

<a id="rule-no-os-var-names"></a>
- **Never name script variables after common environment or OS variables.** Why: sourcing a system file overwrites
  them (`VERSION`).

<a id="rule-temp-extension"></a>
- **Keep the real extension on temporary files.** Why: Xray picks the config format from the extension.

<a id="rule-pkill"></a>
- **Before any `pkill -f`, check the pattern cannot match the calling command line; exit 143 means something sent
  SIGTERM.** Why: the pattern can kill your own shell.

<a id="rule-test-interruption"></a>
- **Test interruption the way a terminal delivers it.** Why: a signal sent to a background job without job control is
  ignored, so the test proves nothing.

<a id="rule-no-outside-unreachable"></a>
- **Tests on a computer with a VPN must not rely on outside addresses being unreachable.** Why: the VPN may reach them
  anyway.

<a id="rule-ban-test-address"></a>
- **Test a ban from a non-loopback address.** Why: tools such as fail2ban ignore loopback.

<a id="rule-load-source"></a>
- **A load test needs a source that can carry the load, and stops and says so when the source gives up.** Why:
  counting rate-limit refusals as results makes a failed test look complete.

<a id="rule-test-matrix"></a>
- **Test every script end to end against a real Xray server before shipping, including crash and restart, a second
  start, a stop request and a server outage.** Why: the first success hides the cases a real run meets.

<a id="rule-restartable"></a>
- **Long runs must be restartable by a non-expert without thinking.** Why: sessions get closed; a restart must pick
  up cleanly.

<a id="rule-session-window"></a>
- **Design remote test packages around the session window, not around the list of tests.** Why: remote sessions are
  short; one package should cover several tests and survive being closed.

<a id="rule-bundle-binaries"></a>
- **Bundle binaries in packages with a pinned version and SHA-256; never download on the target.** Why: downloads
  fail on restricted or corporate networks.

<a id="rule-one-step"></a>
- **Give one command per step, say where it runs, and give only what runs now.** Why: pasted extras run too, and a
  bare domain inside a command becomes a link.

<a id="rule-zombie"></a>
- **Run test containers with an init process.** Why: a killed process left as a zombie looks alive to a lock check.

<a id="secrets"></a>
## Secrets and privacy

<a id="rule-no-secrets-printed"></a>
- **Scripts never print secrets; they say where the secret is.** Why: then any session can be logged safely.

<a id="rule-own-client-id"></a>
- **A link on a person's or device you do not control counts as leaked once that use is over: rotate the keys.**
  Why: there is no per-person [client ID](80-terms.md#t-client-id) yet, so one leaked link means new links for everyone
  ([Operate: a tester's own client ID](40-operate.md#tester-id)).

<a id="rule-hidden-secret-prompt"></a>
- **Ask secrets where hiding is proven, and test that the log does not contain them.** Why: some device shells cannot
  hide typing.

<a id="rule-no-access-log"></a>
- **Look at what a log actually contains; a privacy tool must not keep a record of where its user goes.** Why: Xray
  writes every connection to the journal unless the access log is set to `none`.

<a id="rule-read-redacted"></a>
- **Read a redacted file before committing it; a safety scan must also catch the shapes its own redaction can
  leave.** Why: a partial replacement can leave part of an address behind.

<a id="rule-exclude-secrets"></a>
- **Exclude secrets by name at any depth.** Why: a pattern that matches only the top level still lists nested copies.

<a id="rule-delete-proven-duplicates"></a>
- **Delete only what a content check proves is kept elsewhere; back up private data outside the repository.** Why:
  copies hide in archives, and a name match is not a content match.

<a id="rule-publish-safe"></a>
- **Keep a repository publish-safe from the first commit: private values outside it, a pre-commit scan on.** Why:
  a value once committed is hard to withdraw.
