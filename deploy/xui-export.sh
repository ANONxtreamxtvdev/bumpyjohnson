#!/bin/bash
# Export from XUI.one for `panelctl import xui`. READ-ONLY: only SELECT
# queries; nothing in XUI changes.
#
# Exported: resellers (not admins), reseller groups, packages, bouquets, live
# categories, live channels (name, logo, EPG id, category, order), lines, and
# server slots: each server's number and name and which channels ran on it
# (no addresses, passwords or keys), so channels keep their places.
# Never exported: server addresses or logins, admin accounts, settings, logs,
# activity, IP history, blocked lists, emails. Channel source addresses only
# with --with-sources (for a full move).
#
# Usage (as root on the XUI main server):
#   bash xui-export.sh [--with-sources] [output-file]
#   bash xui-export.sh --groups-only [output-file]
# --groups-only: just reseller groups, packages and which group each reseller
# is in (reseller ids only: no names, passwords or lines).
# The file holds customer logins: it is created readable by root only. Move it
# only to your own new main server, and delete it after the import.
set -euo pipefail

SOURCES=0
GROUPS_ONLY=0
OUT=""
for a in "$@"; do
    case "$a" in
        --with-sources) SOURCES=1 ;;
        --groups-only) GROUPS_ONLY=1 ;;
        -*) echo "unknown option $a" >&2; exit 2 ;;
        *) OUT="$a" ;;
    esac
done
OUT="${OUT:-/root/xui-export-$(date -u +%Y%m%d-%H%M%S).jsonl}"
DB="${XUI_DB:-xui}"

umask 077
: > "$OUT"
q() { mysql -N --raw --batch "$DB" -e "$1" >> "$OUT"; }

# One JSON object per line; "t" says what it is.
q "SELECT JSON_OBJECT('t','export','version',1,'with_sources',$SOURCES,'at',UNIX_TIMESTAMP())"
q "SELECT JSON_OBJECT('t','group','id',group_id,'name',group_name,'is_admin',is_admin,'is_reseller',is_reseller,
      'subresellers',create_sub_resellers) FROM users_groups"
if [ "$GROUPS_ONLY" = 1 ]; then
q "SELECT JSON_OBJECT('t','reseller_group','id',u.id,'group',u.member_group_id)
   FROM users u JOIN users_groups g ON g.group_id = u.member_group_id WHERE g.is_admin = 0"
else
q "SELECT JSON_OBJECT('t','reseller','id',u.id,'username',u.username,'password',u.password,
      'group',u.member_group_id,'owner',u.owner_id,'credits',u.credits,'notes',COALESCE(u.notes,''),
      'status',u.status,'override_packages',COALESCE(u.override_packages,''),'created',u.date_registered)
   FROM users u JOIN users_groups g ON g.group_id = u.member_group_id WHERE g.is_admin = 0"
q "SELECT JSON_OBJECT('t','admin_id','id',u.id)
   FROM users u JOIN users_groups g ON g.group_id = u.member_group_id WHERE g.is_admin = 1"
fi
q "SELECT JSON_OBJECT('t','package','id',id,'name',package_name,'is_trial',is_trial,'is_official',is_official,
      'trial_credits',trial_credits,'official_credits',official_credits,
      'trial_duration',trial_duration,'trial_unit',trial_duration_in,
      'official_duration',official_duration,'official_unit',official_duration_in,
      'groups',COALESCE(\`groups\`,'[]'),'bouquets',COALESCE(bouquets,'[]'),'max_connections',max_connections,
      'outputs',COALESCE(output_formats,'[]'),'is_restreamer',is_restreamer,'is_addon',is_addon)
   FROM users_packages"
if [ "$GROUPS_ONLY" = 0 ]; then
q "SELECT JSON_OBJECT('t','bouquet','id',id,'name',bouquet_name,'channels',COALESCE(bouquet_channels,'[]'),
      'order',COALESCE(bouquet_order,0)) FROM bouquets"
q "SELECT JSON_OBJECT('t','category','id',id,'name',category_name,'order',COALESCE(cat_order,0))
   FROM streams_categories WHERE category_type = 'live'"
if [ "$SOURCES" = 1 ]; then SRC="'sources',COALESCE(stream_source,'[]'),"; else SRC=""; fi
q "SELECT JSON_OBJECT('t','stream','id',id,'name',stream_display_name,'categories',COALESCE(category_id,'[]'),
      'logo',COALESCE(stream_icon,''),'epg_id',COALESCE(channel_id,''),$SRC 'order',COALESCE(\`order\`,0))
   FROM streams WHERE type = 1"
q "SELECT JSON_OBJECT('t','server','id',id,'name',COALESCE(server_name,''),'is_main',COALESCE(is_main,0)) FROM servers"
q "SELECT JSON_OBJECT('t','stream_server','stream',ss.stream_id,'server',ss.server_id,'parent',COALESCE(ss.parent_id,0))
   FROM streams_servers ss JOIN streams s ON s.id = ss.stream_id WHERE s.type = 1"
q "SELECT JSON_OBJECT('t','line','id',id,'owner',member_id,'username',username,'password',password,
      'expires',exp_date,'admin_enabled',admin_enabled,'enabled',enabled,
      'admin_notes',COALESCE(admin_notes,''),'reseller_notes',COALESCE(reseller_notes,''),
      'bouquets',COALESCE(bouquet,'[]'),'outputs',COALESCE(allowed_outputs,'[]'),
      'max_connections',max_connections,'is_restreamer',is_restreamer,'is_trial',is_trial,
      'allowed_ips',COALESCE(allowed_ips,'[]'),'allowed_ua',COALESCE(allowed_ua,'[]'),
      'created',created_at,'package',package_id)
   FROM \`lines\` WHERE COALESCE(is_mag,0) = 0 AND COALESCE(is_e2,0) = 0"
fi

echo "export written: $OUT ($(stat -c %s "$OUT") bytes, readable by root only)"
echo "contents:"
grep -o '"t": *"[a-z_]*"' "$OUT" | sed 's/"t": *//; s/"//g' | sort | uniq -c
