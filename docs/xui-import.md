# Importing from XUI.one

Two steps: a read-only export on the XUI server, then the import on the new
main server.

## 1. Export (on the XUI main server, as root)

    bash xui-export.sh                  # test import: no channel sources
    bash xui-export.sh --with-sources   # full move
    bash xui-export.sh --groups-only    # reseller groups only (no customer data)

Only SELECT queries; XUI is not changed. The file (`/root/xui-export-*.jsonl`,
readable by root only) holds resellers (not admins), packages, bouquets, live
categories, live channels and lines, plus each server's number and name and
which channels ran on it (no addresses or logins). It never holds server
addresses or logins, admin accounts, settings, logs, activity, IP history,
blocked lists or emails. **It holds customer logins**: copy it only to your own new
main server and delete it from both servers after the import.

## 2. Import (on the new main server)

    panelctl import xui - < /root/xui-export-....jsonl              # preview
    panelctl import xui - --apply < /root/xui-export-....jsonl      # import
    panelctl import xui FILE --parts lines,resellers,groups,packages,bouquets,channels
    panelctl import xui FILE --with-sources --apply                  # full move
    panelctl import xui FILE --details    # name the lines/resellers in notes

The preview does the whole import and undoes it, so it shows exactly what
`--apply` will do. Running it again skips everything already imported.

**Server slots.** XUI's servers become empty slots under Servers → Load
balancers, each with its channels. When you add a load balancer, choose
"Takes the place of" (or "Fill slot" on an existing one): once it is online,
that slot's channels are placed on it, the old parent server first. Channels
whose slots are all still empty play on any load balancer meanwhile.

What changes to fit:

- Line usernames and passwords keep their spaces and symbols (new lines made
  here still use letters, digits and `_ . @ -`).
- Connections: XUI's 0 (unlimited) becomes 1000; anything above 1000 too.
- Reseller credits and package prices with a fraction are rounded up.
- Reseller usernames become lowercase letters, digits and `_ . -`
  (renamed ones are listed); names taken here get `-xui`.
- Reseller passwords are kept (XUI's SHA-512) and replaced by Argon2id the
  first time each reseller signs in.
- A package that is both paid and trial in XUI becomes two packages
  ("Name" and "Name (trial)"); months count as 30 days, years as 365.
- XUI's reseller groups become reseller groups here (Customers → Reseller
  groups) with the same packages and sub-reseller right; each reseller is put
  in their group and keeps only XUI's per-reseller extra packages as extras.
  Per-reseller prices are not kept (one price per package). Resellers
  imported before groups existed are moved into their group by a later
  `--groups-only` export imported with `--parts groups`.
- Lines of resellers not imported, or with no owner, go to the admins.
- Channels without sources pull nothing until sources are added.
