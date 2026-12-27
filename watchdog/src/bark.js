// Envoi vers l'iPhone par Bark. Le contenu est chiffré ici et déchiffré dans l'application :
// ni le serveur de Bark ni Apple ne peuvent le lire.
// Réglage dans Bark : AES256, GCM, noPadding.
const IV_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
// Apple refuse les notifications de plus de 4 Ko, une fois chiffrées.
const MAX_BYTES = 2_400;

const encoder = new TextEncoder();

export async function encrypt(key, message) {
  // Bark attend un IV écrit en 12 caractères ; il doit être différent à chaque message.
  const iv = Array.from(crypto.getRandomValues(new Uint8Array(12)), (byte) => IV_CHARS[byte % 64]).join("");
  const aes = await crypto.subtle.importKey("raw", encoder.encode(key), "AES-GCM", false, ["encrypt"]);
  const sealed = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv: encoder.encode(iv) },
    aes,
    encoder.encode(JSON.stringify(message)),
  );
  return { ciphertext: btoa(String.fromCharCode(...new Uint8Array(sealed))), iv };
}

export async function sendBark(env, { title, text, urgent, url }) {
  const message = {
    title,
    body: text,
    group: "Wazuh",
    // « critical » sonne même en mode silencieux, si l'application y est autorisée.
    level: urgent ? "critical" : "timeSensitive",
    ...(url && { url }),
  };
  while (encoder.encode(JSON.stringify(message)).length > MAX_BYTES) {
    message.body = `${message.body.slice(0, Math.floor(message.body.length * 0.9) - 1)}…`;
  }
  const response = await fetch(`${env.BARK_SERVER}/push`, {
    method: "POST",
    headers: { "Content-Type": "application/json; charset=utf-8" },
    signal: AbortSignal.timeout(10_000),
    body: JSON.stringify({ device_key: env.BARK_DEVICE, ...(await encrypt(env.BARK_KEY, message)) }),
  });
  await response.body?.cancel();
  if (!response.ok) throw new Error(`Bark : ${response.status}`);
}
