// Envoi vers un salon Discord, par un webhook. Son adresse est un secret : qui la connaît peut
// écrire dans le salon.
const RED = 0xe5484d;
const ORANGE = 0xf5a524;
const GREEN = 0x30a46c;
// Discord refuse une description de plus de 4096 caractères, et un titre de plus de 256.
// Le texte peut doubler de taille une fois ses signes échappés par `plain`.
const MAX_TEXT = 1_900;
const MAX_TEXT_WITH_LOGS = 1_000;
const MAX_LOGS = 1_800;
const MAX_WAIT = 5_000;

const cut = (text, max) => (text.length > max ? `${text.slice(0, max)}…` : text);
// Un journal peut contenir des signes que Discord prendrait pour de la mise en forme.
const plain = (text) => text.replace(/[\\*_~`|<>[\]]/g, "\\$&");
const block = (text) => `\n\`\`\`\n${text.replaceAll("`", "'")}\n\`\`\``;

export function toDiscord({ title, text, details, logs, urgent, good, url }) {
  // Une panne n'a pas de journal : ses `details`, courts, disent quoi regarder.
  const body = logs === undefined ? (details ?? text) : text;
  const description = plain(cut(body, logs ? MAX_TEXT_WITH_LOGS : MAX_TEXT)) + (logs ? block(cut(logs, MAX_LOGS)) : "");
  return {
    // La mention fait sonner le téléphone même si le salon est réglé sur « mentions uniquement ».
    content: urgent ? "@everyone" : "",
    allowed_mentions: { parse: urgent ? ["everyone"] : [] },
    embeds: [{ title: plain(cut(title, 200)).slice(0, 256), description, color: good ? GREEN : urgent ? RED : ORANGE, ...(url && { url }) }],
  };
}

export async function sendDiscord(env, message) {
  const body = JSON.stringify(toDiscord(message));
  for (let retried = false; ; retried = true) {
    const response = await fetch(env.DISCORD_URL, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      signal: AbortSignal.timeout(10_000),
      body,
    });
    await response.body?.cancel();
    if (response.ok) return;
    const wait = Number(response.headers.get("Retry-After") ?? NaN) * 1000;
    if (response.status !== 429 || retried || !(wait <= MAX_WAIT)) throw new Error(`Discord : ${response.status}`);
    await scheduler.wait(wait);
  }
}
