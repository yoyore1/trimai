import * as x509 from "@peculiar/x509";

/// What the App Store says about somebody's plan, once its signature holds.
export interface Purchase { originalTransactionId: string; expiresDate: number }

const bytes = (text: string) => Uint8Array.from(atob(text.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
const read = (part: string) => JSON.parse(new TextDecoder().decode(bytes(part)));
const hex = (data: ArrayBuffer) => [...new Uint8Array(data)].map((b) => b.toString(16).padStart(2, "0")).join("");

/// The signed purchase StoreKit gives the app. Nil unless Apple signed it, for this app, and the plan still runs.
export async function purchase(proof: string, bundleID: string, root: string, now = Date.now()): Promise<Purchase | null> {
  try {
    const parts = proof.split(".");
    if (parts.length !== 3 || proof.length > 20_000) return null;
    const header = read(parts[0]);
    if (header.alg !== "ES256" || !Array.isArray(header.x5c) || header.x5c.length !== 3) return null;
    const [leaf, middle, top] = header.x5c.map((text: string) => new x509.X509Certificate(bytes(text)));
    if (hex(await crypto.subtle.digest("SHA-256", top.rawData)) !== root) return null;
    // Apple's own marks for the App Store's signing certificates. Its other certificates come from the same root.
    if (!leaf.getExtension("1.2.840.113635.100.6.11.1") || !middle.getExtension("1.2.840.113635.100.6.2.1")) return null;

    const body = read(parts[1]);
    const signed = new Date(body.signedDate);
    if (!(body.signedDate <= now + 300_000)) return null;
    if (!(await middle.verify({ publicKey: top, date: signed })) || !(await leaf.verify({ publicKey: middle, date: signed }))) return null;
    const key = await crypto.subtle.importKey("spki", leaf.publicKey.rawData, { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
    const text = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
    if (!(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, bytes(parts[2]), text))) return null;

    // "Sandbox" is Apple's own test store, which App Review uses too.
    if (body.bundleId !== bundleID || !["Production", "Sandbox"].includes(body.environment)) return null;
    if (body.revocationDate || !(body.expiresDate > now) || typeof body.originalTransactionId !== "string") return null;
    return { originalTransactionId: `${body.environment}-${body.originalTransactionId}`, expiresDate: body.expiresDate };
  } catch {
    return null;
  }
}
