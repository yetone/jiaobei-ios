#!/usr/bin/env node
/**
 * Upload build/export/Jiaobei.ipa to App Store Connect (TestFlight),
 * wait for Apple processing, set Chinese beta release notes, then attach the
 * build to every beta group and submit it for beta review.
 *
 * Prerequisites:
 *   1. App record for Bundle ID `me.yetone.jiaobei` created once in App Store Connect.
 *   2. ASC API Key `.p8` in ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
 *      (Admin role: beta groups reject lower-role keys with 403 FORBIDDEN_ERROR).
 *
 * Set SKIP_DISTRIBUTE=1 to stop after the release notes: the build is uploaded
 * but not added to any beta group nor submitted for beta review.
 * Set SKIP_UPLOAD=1 to resume after altool already uploaded this IPA (e.g. a later
 * step failed): it skips altool and picks up at processing.
 */

import { execFileSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const BUNDLE_ID = "me.yetone.jiaobei";
const KEY_ID = process.env.ASC_KEY_ID || "36X8J77SU2";
const ISSUER_ID = process.env.ASC_ISSUER_ID || "64707609-fd18-45f6-a606-bee75085b87a";
const KEY_PATH = path.join(
  process.env.HOME,
  ".appstoreconnect",
  "private_keys",
  `AuthKey_${KEY_ID}.p8`
);
const IPA_PATH = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  "../build/export/Jiaobei.ipa"
);
const WHATS_NEW =
  "本版更新：①使用与配置引导全面改为图文为主——顶部可切换「AirPods / 双耳同抛 / 手机晃动」，AirPods 四步支持左右滑动，内置耳机连接、系统「运动与健身」授权、关闭「自动人耳检测」、正反面对照及枕头轻抛示意图，并保留实时传感器状态。②校准页、双耳声学实验室垫面摆放图与设置页顶部引导入口同步升级为同套配图，去掉重复长文。③同时包含 1.1.1 的单只 AirPods 防误触发修复与手机陀螺仪双杯同掷。";

const privateKey = fs.readFileSync(KEY_PATH, "utf8");

function makeJWT() {
  const b64u = (obj) => Buffer.from(JSON.stringify(obj)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const header = b64u({ alg: "ES256", kid: KEY_ID, typ: "JWT" });
  const payload = b64u({ iss: ISSUER_ID, iat: now, exp: now + 900, aud: "appstoreconnect-v1" });
  const sig = crypto
    .sign("sha256", Buffer.from(`${header}.${payload}`), {
      key: privateKey,
      dsaEncoding: "ieee-p1363",
    })
    .toString("base64url");
  return `${header}.${payload}.${sig}`;
}

async function asc(method, endpoint, body) {
  // A dropped connection to App Store Connect shouldn't kill a release that has
  // already uploaded, so network-level failures are retried a few times.
  let res;
  for (let attempt = 1; ; attempt++) {
    try {
      res = await fetch(`https://api.appstoreconnect.apple.com${endpoint}`, {
        method,
        headers: {
          Authorization: `Bearer ${makeJWT()}`,
          ...(body ? { "Content-Type": "application/json" } : {}),
        },
        body: body ? JSON.stringify(body) : undefined,
      });
      break;
    } catch (err) {
      if (attempt >= 4) throw err;
      console.warn(`${method} ${endpoint.split("?")[0]} failed (${err.cause?.code ?? err.message}); retrying...`);
      await sleep(5000 * attempt);
    }
  }
  const text = await res.text();
  return { status: res.status, json: text ? JSON.parse(text) : {} };
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function main() {
  if (!fs.existsSync(IPA_PATH)) {
    console.error(`IPA not found: ${IPA_PATH}`);
    process.exit(1);
  }

  // 1. Confirm App record exists in App Store Connect
  const apps = await asc("GET", `/v1/apps?filter[bundleId]=${encodeURIComponent(BUNDLE_ID)}`);
  const app = (apps.json.data || []).find((a) => a.attributes.bundleId === BUNDLE_ID);
  if (!app) {
    console.error(`App record for ${BUNDLE_ID} does not exist in App Store Connect yet.`);
    console.error("Create it once at https://appstoreconnect.apple.com/apps then rerun this script.");
    process.exit(2);
  }
  console.log(`Found App Store Connect app: ${app.attributes.name} (id=${app.id})`);

  // 2. Upload IPA via altool. altool can print "UPLOAD FAILED" and still exit 0,
  // so check its output, and only ever track the build number inside this IPA.
  const plist = execFileSync("sh", ["-c", `unzip -p "$1" 'Payload/*.app/Info.plist' | plutil -convert json -o - -`, "sh", IPA_PATH]);
  const info = JSON.parse(plist.toString());
  const buildNumber = info.CFBundleVersion;
  if (process.env.SKIP_UPLOAD) {
    console.log(`SKIP_UPLOAD set: not uploading; resuming with ${info.CFBundleShortVersionString} build ${buildNumber}.`);
  } else {
  console.log(`Uploading ${IPA_PATH} (${info.CFBundleShortVersionString} build ${buildNumber}) ...`);
  let uploadLog = "";
  try {
    uploadLog = execFileSync(
      "sh",
      ["-c", 'xcrun altool --upload-app -f "$1" -t ios --apiKey "$2" --apiIssuer "$3" 2>&1', "sh", IPA_PATH, KEY_ID, ISSUER_ID],
      { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 }
    );
  } catch (err) {
    uploadLog = `${err.stdout ?? ""}`;
    console.error(uploadLog);
    console.error("altool upload failed.");
    process.exit(1);
  }
  console.log(uploadLog);
  if (/UPLOAD FAILED|Failed to upload/.test(uploadLog)) {
    console.error("altool reported a failed upload.");
    process.exit(1);
  }
  }

  // 3. Poll until latest build finishes processing
  console.log("Waiting for Apple TestFlight processing...");
  let build = null;
  for (let i = 0; i < 60; i++) {
    const r = await asc(
      "GET",
      `/v1/builds?filter[app]=${app.id}&filter[version]=${encodeURIComponent(buildNumber)}&filter[preReleaseVersion.version]=${encodeURIComponent(info.CFBundleShortVersionString)}&sort=-uploadedDate&limit=1`
    );
    build = r.json.data?.[0];
    const state = build?.attributes?.processingState;
    console.log(`[${new Date().toTimeString().slice(0, 8)}] build=${buildNumber} state=${state ?? "not yet visible"}`);
    if (state === "VALID") break;
    if (state === "FAILED" || state === "INVALID") {
      console.error("Build processing failed:", JSON.stringify(build));
      process.exit(1);
    }
    await sleep(15000);
  }
  if (build?.attributes?.processingState !== "VALID") {
    console.error("Timed out waiting for VALID processing state.");
    process.exit(1);
  }

  // 4. Update zh-Hans beta release notes
  const locs = await asc("GET", `/v1/builds/${build.id}/betaBuildLocalizations`);
  const zhLoc = (locs.json.data || []).find((x) => x.attributes.locale === "zh-Hans");
  if (zhLoc) {
    await asc("PATCH", `/v1/betaBuildLocalizations/${zhLoc.id}`, {
      data: { type: "betaBuildLocalizations", id: zhLoc.id, attributes: { whatsNew: WHATS_NEW } },
    });
  } else {
    await asc("POST", "/v1/betaBuildLocalizations", {
      data: {
        type: "betaBuildLocalizations",
        attributes: { locale: "zh-Hans", whatsNew: WHATS_NEW },
        relationships: { build: { data: { type: "builds", id: build.id } } },
      },
    });
  }

  // 5. Attach the build to every beta group (internal + external) and submit it for
  // beta review. Without this the build sits in App Store Connect but never reaches
  // testers — the public link keeps serving the previous version. Only an Admin-level
  // API key is allowed to touch beta groups, so this script is pinned to that key.
  if (!process.env.SKIP_DISTRIBUTE) {
    const groups = await asc(
      "GET",
      `/v1/apps/${app.id}/betaGroups?limit=200&fields[betaGroups]=name,isInternalGroup,hasAccessToAllBuilds,publicLink`
    );
    const targets = groups.json.data || [];
    if (targets.length === 0) {
      console.error("No beta groups found for this app; cannot distribute the build.");
      process.exit(1);
    }
    for (const g of targets) {
      if (g.attributes.isInternalGroup && g.attributes.hasAccessToAllBuilds) {
        // Such groups already receive every build automatically.
        console.log(`Group "${g.attributes.name}" gets all builds automatically; skipping.`);
        continue;
      }
      const attached = await asc("POST", `/v1/betaGroups/${g.id}/relationships/builds`, {
        data: [{ type: "builds", id: build.id }],
      });
      if (attached.status >= 300) {
        console.error(
          `Failed to attach build to group "${g.attributes.name}": ` +
            `${attached.json?.errors?.[0]?.code} ${attached.json?.errors?.[0]?.detail ?? ""}`
        );
        process.exit(1);
      }
      console.log(
        `Attached build ${build.attributes.version} to group "${g.attributes.name}"` +
          `${g.attributes.isInternalGroup ? " (internal)" : " (external)"}.`
      );
    }

    const submitted = await asc("POST", "/v1/betaAppReviewSubmissions", {
      data: {
        type: "betaAppReviewSubmissions",
        relationships: { build: { data: { type: "builds", id: build.id } } },
      },
    });
    if (submitted.status >= 300) {
      const code = submitted.json?.errors?.[0]?.code;
      // Already submitted (422 INVALID_QC_STATE) is fine — it just means review is in flight.
      if (submitted.status !== 422) {
        console.error(`Beta review submission failed: ${code} ${submitted.json?.errors?.[0]?.detail ?? ""}`);
        process.exit(1);
      }
      console.log(`Beta review already submitted (${code}).`);
    } else {
      console.log(
        `Submitted build ${build.attributes.version} for beta review: ` +
          `${submitted.json?.data?.attributes?.betaReviewState}.`
      );
    }

    const review = await asc("GET", `/v1/builds/${build.id}/betaAppReviewSubmission`);
    console.log(`betaReviewState: ${review.json?.data?.attributes?.betaReviewState ?? "not submitted"}`);
    console.log(
      "External testers only see this build once beta review approves it " +
        `(check: /v1/builds/${build.id}/betaAppReviewSubmission → APPROVED).`
    );
  }

  console.log(`TestFlight build ${build.attributes.version} is VALID and distributed.`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
