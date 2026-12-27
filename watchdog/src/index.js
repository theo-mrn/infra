// Veilleur : chaque minute, Wazuh lui envoie la liste des nœuds vivants. Il prévient, par ntfy et
// par e-mail, quand un nœud manque à la liste ou quand Wazuh lui-même se tait.
// Il tourne chez Cloudflare, donc il survit à une panne du cluster entier.
import { DurableObject } from "cloudflare:workers";

const MINUTE = 60_000;
const REMINDER = 24 * 60 * MINUTE;
const RETRY = 5 * MINUTE;
// Un nœud doit manquer deux fois de suite : au retour de Wazuh, la première liste est incomplète.
const MISSES = 2;

const paris = (ms) =>
  new Date(ms).toLocaleString("fr-FR", { timeZone: "Europe/Paris", dateStyle: "short", timeStyle: "short" });

export class Watchdog extends DurableObject {
  async beat(alive) {
    const { storage } = this.ctx;
    const now = Date.now();
    const state = await this.load();
    const back = state.down.filter((node) => alive.includes(node));

    for (const node of this.env.NODES) state.misses[node] = alive.includes(node) ? 0 : (state.misses[node] ?? 0) + 1;
    const lost = this.env.NODES.filter((node) => state.misses[node] >= MISSES && !state.down.includes(node));
    state.down = state.down.filter((node) => !back.includes(node)).concat(lost);

    if (state.silent) state.pending.push({ id: crypto.randomUUID(), title: "Wazuh est de retour", text: `Reprise le ${paris(now)}.` });
    if (lost.length) {
      state.pending.push({
        id: crypto.randomUUID(),
        title: `${lost.join(", ")} ne répond plus`,
        text:
          `Constaté le ${paris(now)}. Le nœud est en panne, ou seulement son agent Wazuh.\n` +
          "À regarder : kubectl get nodes, puis systemctl status wazuh-agent sur le nœud.",
        urgent: true,
      });
    }
    if (back.length) state.pending.push({ id: crypto.randomUUID(), title: `${back.join(", ")} est de retour`, text: `Reprise le ${paris(now)}.` });

    state.silent = false;
    state.lastBeat = now;
    await storage.put("state", state);
    // Chaque liste reçue repousse l'alarme : elle ne sonne donc que si Wazuh se tait.
    await storage.setAlarm(now + this.env.SILENCE_MINUTES * MINUTE);
    await this.deliver();
  }

  async alarm() {
    const { storage } = this.ctx;
    const state = await this.load();
    const { lastBeat } = state;
    // Une alarme rejouée pour un message non parti ne doit pas en ajouter un second.
    if (!state.pending.some((message) => message.silence)) {
      state.pending.push({
        id: crypto.randomUUID(),
        title: "Wazuh ne répond plus",
        text:
          `Dernier signe de vie : ${paris(lastBeat)}. Wazuh, sgp2 ou tout le cluster est en panne : ` +
          "aucune alerte n'est garantie.\nÀ regarder : kubectl get nodes, puis kubectl -n wazuh get pods.",
        urgent: true,
        silence: true,
      });
    }
    state.silent = true;
    await storage.put("state", state);
    const delivered = await this.deliver();
    // Un signe de vie arrivé entre-temps a déjà réglé la prochaine alarme.
    if ((await this.load()).lastBeat === lastBeat) await storage.setAlarm(Date.now() + (delivered ? REMINDER : RETRY));
  }

  async load() {
    return (await this.ctx.storage.get("state")) ?? { lastBeat: 0, silent: false, down: [], misses: {}, pending: [] };
  }

  // Un message reste en attente tant qu'aucun des deux canaux ne l'a accepté.
  async deliver() {
    while (true) {
      const state = await this.load();
      const [message] = state.pending;
      if (!message) return true;
      const results = await Promise.allSettled([this.ntfy(message), this.mail(message)]);
      for (const { reason } of results) if (reason) console.error("Envoi échoué", String(reason));
      if (results.every(({ status }) => status === "rejected")) return false;
      const latest = await this.load();
      latest.pending = latest.pending.filter(({ id }) => id !== message.id);
      await this.ctx.storage.put("state", latest);
    }
  }

  async ntfy({ title, text, urgent }) {
    const { origin, pathname } = new URL(this.env.NTFY_URL);
    const response = await fetch(origin, {
      method: "POST",
      signal: AbortSignal.timeout(10_000),
      body: JSON.stringify({
        topic: pathname.slice(1),
        title,
        message: text,
        priority: urgent ? 5 : 3,
        tags: [urgent ? "rotating_light" : "white_check_mark"],
      }),
    });
    await response.body?.cancel();
    if (!response.ok) throw new Error(`ntfy : ${response.status}`);
  }

  async mail({ title, text }) {
    await this.env.EMAIL.send({
      from: { email: this.env.MAIL_FROM, name: "Veilleur" },
      to: this.env.MAIL_TO,
      subject: title,
      text,
    });
  }
}

// Comparaison à durée constante, sur des empreintes de même taille.
async function sameSecret(a, b) {
  const digest = (s) => crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  const [x, y] = await Promise.all([digest(a), digest(b)]);
  return crypto.subtle.timingSafeEqual(x, y);
}

export default {
  async fetch(request, env) {
    if (request.method !== "POST" || new URL(request.url).pathname !== "/beat") {
      return new Response(null, { status: 404 });
    }
    const sent = request.headers.get("Authorization") ?? "";
    if (!env.TOKEN || !(await sameSecret(sent, `Bearer ${env.TOKEN}`))) {
      return new Response(null, { status: 401 });
    }
    const [prefix, ...alive] = (await request.text()).trim().split(/\s+/);
    if (prefix !== "alive:") return new Response(null, { status: 400 });
    await env.WATCHDOG.getByName("wazuh").beat(alive);
    return new Response(null, { status: 204 });
  },
};
