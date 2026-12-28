# Programme guide (EPG)

Admin panel → **EPG**.

1. **Add a guide source**: a name and an XMLTV address (plain or `.gz`),
   and how often to download it (default every 12 hours). The address is
   stored encrypted and only its host is shown, because guide addresses
   sometimes contain a provider login. Addresses on this server or the local
   network are refused.
2. **Match channels**: "Find matches" lists channels with no EPG id whose name
   matches exactly one guide channel (case, punctuation and tags like HD or
   4K are ignored). Nothing changes until you click "Use these matches". You
   can also set a channel's EPG id by hand under Channels; the field suggests
   guide channels as you type.
3. Programmes appear within about a minute: the source is downloaded again
   whenever channels get new EPG ids.

What is stored: every channel in each guide file (for searching and
matching), and programmes only for the channels your streams use, from 2 days
ago to 14 days ahead. A failed download (server down, broken or cut-off file)
is shown on the EPG screen and the previous guide stays in place.

Apps get the guide from `xmltv.php` (from yesterday on) and from
`player_api.php` (`get_short_epg`, `get_simple_data_table`), only for the
channels in the line's bouquets.
