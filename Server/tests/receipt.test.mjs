// Makes a pretend Apple and checks that only a purchase signed by it, for this app and still running, gets through.
// Run from a folder that has @peculiar/x509: node Server/tests/receipt.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import * as x509 from "@peculiar/x509";
import { purchase } from "../pip/receipt.ts";

const day = 86_400_000, now = Date.now();
const dates = { notBefore: new Date(now - day), notAfter: new Date(now + 365 * day) };
const mark = (id) => new x509.Extension(id, false, new Uint8Array([5, 0]));
const keys = (namedCurve) => crypto.subtle.generateKey({ name: "ECDSA", namedCurve }, true, ["sign", "verify"]);
const base64 = (data) => Buffer.from(data).toString("base64url");

async function apple({ leafMark = "1.2.840.113635.100.6.11.1" } = {}) {
  const [a, b, c] = [await keys("P-384"), await keys("P-384"), await keys("P-256")];
  const how = { name: "ECDSA", hash: "SHA-384" };
  const top = await x509.X509CertificateGenerator.createSelfSigned({ serialNumber: "01", name: "CN=Root", ...dates, signingAlgorithm: how, keys: a });
  const middle = await x509.X509CertificateGenerator.create({ serialNumber: "02", subject: "CN=Middle", issuer: "CN=Root", ...dates, signingAlgorithm: how, publicKey: b.publicKey, signingKey: a.privateKey, extensions: [mark("1.2.840.113635.100.6.2.1")] });
  const leaf = await x509.X509CertificateGenerator.create({ serialNumber: "03", subject: "CN=Leaf", issuer: "CN=Middle", ...dates, signingAlgorithm: how, publicKey: c.publicKey, signingKey: b.privateKey, extensions: [mark(leafMark)] });
  const root = Buffer.from(await crypto.subtle.digest("SHA-256", top.rawData)).toString("hex");
  const sign = async (changes = {}) => {
    const header = base64(JSON.stringify({ alg: "ES256", x5c: [leaf, middle, top].map((one) => Buffer.from(one.rawData).toString("base64")) }));
    const body = base64(JSON.stringify({ bundleId: "app", environment: "Sandbox", signedDate: now, expiresDate: now + day, originalTransactionId: "7", ...changes }));
    const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, c.privateKey, new TextEncoder().encode(`${header}.${body}`));
    return `${header}.${body}.${base64(signature)}`;
  };
  return { root, sign };
}

test("only a running plan of this app, signed by Apple, gets through", async () => {
  const real = await apple(), fake = await apple(), other = await apple({ leafMark: "1.2.3.4" });
  assert.equal((await purchase(await real.sign(), "app", real.root))?.originalTransactionId, "Sandbox-7");
  assert.equal(await purchase(await fake.sign(), "app", real.root), null, "another root");
  assert.equal(await purchase(await other.sign(), "app", other.root), null, "another kind of Apple certificate");
  assert.equal(await purchase(await real.sign({ bundleId: "else" }), "app", real.root), null, "another app");
  assert.equal(await purchase(await real.sign({ expiresDate: now - 1 }), "app", real.root), null, "ran out");
  assert.equal(await purchase(await real.sign({ revocationDate: now - 1 }), "app", real.root), null, "refunded");
  assert.equal(await purchase(await real.sign({ environment: "Xcode" }), "app", real.root), null, "pretend store");
  const [header, , signature] = (await real.sign()).split(".");
  const [, body] = (await real.sign({ originalTransactionId: "8" })).split(".");
  assert.equal(await purchase(`${header}.${body}.${signature}`, "app", real.root), null, "changed after signing");
  // A chain with Apple's real root pasted on top of somebody else's certificates.
  const mixed = JSON.parse(Buffer.from(header, "base64url")), theirs = JSON.parse(Buffer.from((await fake.sign()).split(".")[0], "base64url"));
  mixed.x5c = [theirs.x5c[0], theirs.x5c[1], mixed.x5c[2]];
  const rest = (await fake.sign()).split(".").slice(1).join(".");
  assert.equal(await purchase(`${base64(JSON.stringify(mixed))}.${rest}`, "app", real.root), null, "borrowed root");
  for (const junk of ["", "a.b.c", "..", "x"]) assert.equal(await purchase(junk, "app", real.root), null);
});
