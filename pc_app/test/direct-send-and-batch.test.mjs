import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

const tempRoot = mkdtempSync(join(tmpdir(), "smart-mpc-batch-test-"));
process.env.SMART_MPC_RUNTIME_DIR = tempRoot;

const { SmartMpcServer } = await import("../src/server.mjs");
const { loadOrCreateConfig } = await import("../src/config.mjs");
const { FirebaseSync } = await import("../src/firebase-sync.mjs");

test("directSendFiles expands files, respects target device selection, and persists config", async () => {
  const sampleDir = join(tempRoot, "samples");
  const nestedDir = join(sampleDir, "nested");
  mkdirSync(nestedDir, { recursive: true });
  const fileA = join(sampleDir, "hello.txt");
  const fileB = join(nestedDir, "world.txt");
  writeFileSync(fileA, "hello", "utf8");
  writeFileSync(fileB, "world!", "utf8");

  const config = loadOrCreateConfig();
  config.trusted_devices["phone-a"] = {
    name: "Redmi",
    token: "tok-a",
    trusted_at: new Date().toISOString()
  };

  const server = new SmartMpcServer({ config });
  const res = server.directSendFiles([sampleDir], "phone-a");
  assert.equal(res.count, 2);
  assert.equal(res.sent_clients, 0);
  assert.equal(res.ok, false);

  server.setTargetDevice("phone-a");
  assert.equal(server.state().selected_target_device_id, "phone-a");
  server.setTargetDevice("unknown-device");
  assert.equal(server.state().selected_target_device_id, "");
  server.setAutoOpenInbox(false);
  assert.equal(server.state().auto_open_inbox, false);

  const imgRes = server.directSendBuffer({
    filename: "clip.png",
    buffer: Buffer.from([137, 80, 78, 71]),
    targetDeviceId: "phone-a"
  });
  assert.equal(imgRes.count, 1);
  assert.equal(imgRes.sent_clients, 0);
  assert.equal(imgRes.ok, false);

  await server.stop();
  rmSync(tempRoot, { recursive: true, force: true });
});

test("FirebaseSync sendLinkToPhone and sendClipboardToPhone attach targetDeviceId only when specific device selected", async () => {
  const addedDocs = [];
  const sync = new FirebaseSync({
    appRoot: "non_existent_folder",
    onLinks: () => {},
    onClipboard: () => {},
    onMemo: () => {}
  });
  sync.db = {
    collection: (name) => ({
      add: async (doc) => {
        addedDocs.push({ name, doc });
        return { id: `mock-${addedDocs.length}` };
      }
    })
  };

  await sync.sendLinkToPhone("https://example.com", "");
  await sync.sendLinkToPhone("https://example.org", "phone-1");
  await sync.sendClipboardToPhone("halo dari pc", "phone-2");

  assert.equal(addedDocs.length, 3);
  assert.equal(addedDocs[0].doc.targetDeviceId, undefined);
  assert.equal(addedDocs[1].doc.targetDeviceId, "phone-1");
  assert.equal(addedDocs[2].doc.type, "clipboard");
  assert.equal(addedDocs[2].doc.text, "halo dari pc");
  assert.equal(addedDocs[2].doc.targetDeviceId, "phone-2");
});
