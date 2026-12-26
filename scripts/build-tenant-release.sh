#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:?Usage: build-tenant-release.sh <semver>}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Invalid semantic version: $VERSION" >&2
  exit 2
fi

ROOT="$(git rev-parse --show-toplevel)"
SOURCE_DATE_EPOCH="$(git log -1 --format=%ct)"
SOURCE_COMMIT="$(git rev-parse HEAD)"
export SOURCE_DATE_EPOCH SOURCE_COMMIT
OUT="$ROOT/release-output"
WORK="$OUT/bundle"
rm -rf "$OUT"
mkdir -p "$WORK/migrations" "$WORK/functions" "$WORK/apps/tenant" "$WORK/config"

cp "$ROOT"/supabase/tenant-template/migrations/*.sql "$WORK/migrations/"
cp -R "$ROOT"/supabase/functions/dropbox-backup "$WORK/functions/"
cp -R "$ROOT"/supabase/functions/send-calendar-reminders "$WORK/functions/"
cp "$ROOT"/tenant.html "$WORK/tenant.html"
cp "$ROOT"/apps/tenant/tenant-bootstrap.js "$WORK/apps/tenant/"
cp "$ROOT"/apps/tenant/tenant-route.js "$WORK/apps/tenant/"
cp "$ROOT"/apps/tenant/runtime-config.js "$WORK/apps/tenant/"
cp "$ROOT"/apps/tenant/tenant-app.mjs "$WORK/apps/tenant/"
cp "$ROOT"/supabase/tenant-template/config/*.json "$WORK/config/"
cp "$ROOT"/supabase/tenant-template/README.md "$WORK/README.md"

VERSION="$VERSION" WORK="$WORK" SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" SOURCE_COMMIT="$SOURCE_COMMIT" node --input-type=module <<'NODE'
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
const root=process.env.WORK;
const files=[];
function walk(dir){
  for(const entry of fs.readdirSync(dir,{withFileTypes:true}).sort((a,b)=>a.name.localeCompare(b.name))){
    const full=path.join(dir,entry.name);
    if(entry.isDirectory()) walk(full);
    else if(entry.name!=="release.json"){
      const rel=path.relative(root,full).split(path.sep).join("/");
      const bytes=fs.readFileSync(full);
      files.push({path:rel,sha256:crypto.createHash("sha256").update(bytes).digest("hex")});
    }
  }
}
walk(root);
const migrations=files.filter(x=>x.path.startsWith("migrations/")).map(x=>x.path).sort();
const manifest={
  template_version:process.env.VERSION,
  source_commit:process.env.SOURCE_COMMIT,
  created_at:new Date(Number(process.env.SOURCE_DATE_EPOCH)*1000).toISOString(),
  release_format:"tekgo-tenant-template-v1",
  features:{calendar_reminders:true,first_admin_invitation:true,dropbox_backup:false},
  migrations,
  edge_functions:[
    {name:"send-calendar-reminders",path:"functions/send-calendar-reminders",status:"deploy"},
    {name:"dropbox-backup",path:"functions/dropbox-backup",status:"blocked_until_oauth_callback_mode_is_approved"}
  ],
  tenant_entry:"tenant.html",
  runtime_config:"apps/tenant/runtime-config.js",
  config_files:["config/auth-config-spec.json","config/storage-config.json","config/cron-config.json"],
  files
};
fs.writeFileSync(path.join(root,"release.json"),JSON.stringify(manifest)+"\n");
NODE

find "$WORK" -type f -exec touch -d "@$SOURCE_DATE_EPOCH" {} +
cd "$WORK"
find . -type f -printf '%P\0' | sort -z | xargs -0 zip -X -D -q "$OUT/tenant-template-$VERSION.zip"
cd "$ROOT"
MANIFEST_SHA256="$(sha256sum "$WORK/release.json" | awk '{print $1}')"
BUNDLE_SHA256="$(sha256sum "$OUT/tenant-template-$VERSION.zip" | awk '{print $1}')"
BUNDLE_KEY="releases/$VERSION/tenant-template.zip"
cat > "$OUT/checksums.txt" <<EOF
template_version=$VERSION
bundle_key=$BUNDLE_KEY
manifest_sha256=$MANIFEST_SHA256
bundle_sha256=$BUNDLE_SHA256
EOF
cat "$OUT/checksums.txt"
