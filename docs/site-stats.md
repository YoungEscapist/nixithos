# Website traffic

The public dashboard lives at `https://nixithos.org/stats/`. It has no link
from the landing pages. Anyone who knows the address can view it. The numbers
and archives in the repository's Releases section are also public.

## Deployment and verification

1. Merge the changes into `main`. The existing Pages workflow publishes
   `site/`. The Site traffic workflow requires a writable `GITHUB_TOKEN`
   for repository contents and mutable prereleases. No personal token is used.
2. Check both workflow runs. The first successful sample creates the technical
   `site-stats` prerelease with five GIF assets and the baseline counts.
   If necessary, run **Site traffic** manually from the main branch.
3. In a fresh browser profile, open the landing page, then the other language.
   Expect two page views, one visit and one first visit of the UTC day. Other
   visitors can increase these numbers too. The dashboard sends no counters.
4. After the next successful sample, open `/stats/`. Check the snapshot
   time, switch time zones, then check the tooltip on a plotted point.
   A blank plot before the first difference is expected. Check the workflow
   log if the snapshot time stops advancing.

## What is collected

The site's own script sends a separate anonymous request for a tiny GitHub
release asset for each event. No external JavaScript runs. Requests omit
credentials, referrer and browser IDs. GitHub receives ordinary network
metadata such as the IP address and user agent. The browser stores a single
last-view timestamp under `nixithos.lastView`. A separate preference stores
the dashboard's UTC offset.

- A view is a visible load of either landing page, including a reload.
- A visit starts after 30 minutes without a page view. Both languages share
  the timestamp. A language switch says nothing about a person's native language.
- The daily counter records the browser's first view each UTC day. Summing
  days counts browser-days. Private windows and cleared storage can overcount.
  When storage is unavailable, the script skips both browser-based estimates.
- Clicks count interactions with the two ISO buttons. The total is the sum
  of the graphical and console buttons. Clicks do not confirm completed transfers.

The script skips recognized crawler and preview user agents, GPC and DNT.
The counts are estimates. Blocked requests, network failures, caching,
spoofed user agents or direct asset downloads can affect them. There is no
protection against deliberate inflation.

## History

Actions requests a sample every five minutes. GitHub can delay or skip runs.
Each sample records a Unix timestamp in seconds and cumulative counters in
the order views, visits, graphical clicks, console clicks, daily first views.
Actions patches a compressed delta series in the prerelease description.
There are no periodic commits. Keep the tag, release description and GIF
assets intact. A missing counter or a decrease stops the workflow.

Pages exports the saved history as `/stats/stats.json` using the workflow's
read-only contents permission. The file is generated in the Pages artifact
and is never committed. The sampling workflow invokes Pages for the first
two observations, changed totals, manual runs and the first sample in each
15-minute UTC window. A normal site deployment also exports the latest history.

The visible dashboard checks that same-origin file every two minutes. It
does not use the visitor's GitHub API quota. The range ends at the newest
published sample. The chart bins differences by the later observation
time. Period endpoints include the chosen minute. Missing observations leave
gaps. A delayed observation includes changes since the previous one.
Time zones are fixed UTC offsets without automatic daylight saving changes.

The live window covers up to 90 days. The sampler moves the oldest blocks
into numbered JSON release assets when it reaches the age or size limit.
Adjacent blocks share one baseline snapshot. The chart only reads the live
window. Older archives are available for manual analysis.
