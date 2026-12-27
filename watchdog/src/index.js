// Veilleur : chaque minute, Wazuh lui envoie la liste des nœuds vivants et, s'il y en a, les signes
// d'intrusion et les alertes importantes. Il prévient sur Discord et par e-mail.
// Il tourne chez Cloudflare, donc il survit à une panne du cluster entier.
import { DurableObject } from "cloudflare:workers";
import { describeAlerts, describeDown, describeSilence, names, time } from "./messages.js";
import { sendDiscord } from "./discord.js";

const MINUTE = 60_000;
const REMINDER = 24 * 60 * MINUTE;
const RETRY = 5 * MINUTE;
// Un nœud doit manquer deux fois de suite : au retour de Wazuh, la première liste est incomplète.
const MISSES = 2;
// Wazuh renvoie une même alerte pendant 20 minutes au plus : au-delà, inutile de s'en souvenir.
const REMEMBER = 60 * MINUTE;

export class Watchdog extends DurableObject {
  // `alive` associe chaque nœud vivant à l'heure de son dernier événement.
  async beat(alive) {
    const { storage } = this.ctx;
    const now = Date.now();
    const state = await this.load();
    const { NODES } = this.env;
    const back = state.down.filter((node) => node in alive);

    for (const node of NODES) state.misses[node] = node in alive ? 0 : (state.misses[node] ?? 0) + 1;
    const lost = NODES.filter((node) => state.misses[node] >= MISSES && !state.down.includes(node));
    state.down = state.down.filter((node) => !back.includes(node)).concat(lost);

    if (state.silent) {
      this.queue(state, { good: true, title: "Wazuh est de retour", text: `Silence de ${time(state.lastBeat)} à ${time(now)}.` });
    }
    if (lost.length) this.queue(state, describeDown(lost, state.seen, NODES.filter((node) => node in alive)));
    if (back.length) {
      const since = back.map((node) => `${node} : absent de ${time(state.seen[node])} à ${time(now)}.`);
      this.queue(state, { good: true, title: `${names(back)} de retour`, text: since.join("\n") });
    }

    Object.assign(state.seen, alive);
    state.silent = false;
    state.lastBeat = now;
    await storage.put("state", state);
    // Chaque liste reçue repousse l'alarme : elle ne sonne donc que si Wazuh se tait.
    await storage.setAlarm(now + this.env.SILENCE_MINUTES * MINUTE);
    await this.deliver();
  }

  async alerts({ url, hits: { hits, total } }) {
    const now = Date.now();
    const state = await this.load();
    const fresh = hits.filter(({ _id }) => !(_id in state.reported));
    if (!fresh.length) return;
    state.reported = Object.fromEntries(Object.entries(state.reported).filter(([, at]) => now - at < REMEMBER));
    for (const { _id } of fresh) state.reported[_id] = now;
    this.queue(state, describeAlerts({ url, hits: fresh, truncated: (total?.value ?? 0) > hits.length }));
    await this.ctx.storage.put("state", state);
    await this.deliver();
  }

  async alarm() {
    const { storage } = this.ctx;
    const state = await this.load();
    const { lastBeat } = state;
    // Une alarme rejouée pour un message non parti ne doit pas en ajouter un second.
    if (!state.pending.some((message) => message.silence)) this.queue(state, describeSilence(lastBeat, state.down));
    state.silent = true;
    await storage.put("state", state);
    const delivered = await this.deliver();
    // Un signe de vie arrivé entre-temps a déjà réglé la prochaine alarme.
    if ((await this.load()).lastBeat === lastBeat) await storage.setAlarm(Date.now() + (delivered ? REMINDER : RETRY));
  }

  async load() {
    const empty = { lastBeat: 0, silent: false, down: [], misses: {}, seen: {}, reported: {}, pending: [] };
    return { ...empty, ...(await this.ctx.storage.get("state")) };
  }

  queue(state, message) {
    state.pending.push({ id: crypto.randomUUID(), ...message });
  }

  // Un seul envoi à la fois, sinon deux appels simultanés enverraient le même message.
  deliver() {
    this.delivering ??= this.flush().finally(() => (this.delivering = null));
    return this.delivering;
  }

  // Un message reste en attente tant qu'aucun des deux canaux ne l'a accepté.
  async flush() {
    while (true) {
      const [message] = (await this.load()).pending;
      if (!message) return true;
      const discord = await this.attempt(() => sendDiscord(this.env, message));
      const mail = await this.attempt(() => this.mail(message, discord));
      if (discord && mail) return false;
      const latest = await this.load();
      latest.pending = latest.pending.filter(({ id }) => id !== message.id);
      await this.ctx.storage.put("state", latest);
    }
  }

  // Renvoie l'erreur, ou rien si l'envoi a réussi.
  async attempt(send) {
    try {
      await send();
    } catch (error) {
      console.error("Envoi échoué", String(error));
      return String(error);
    }
  }

  async mail({ title, text, details }, discordError) {
    const note = discordError ? `\n\nCe message n'est pas arrivé sur Discord (${discordError}).` : "";
    await this.env.EMAIL.send({
      from: { email: this.env.MAIL_FROM, name: "Veilleur" },
      to: this.env.MAIL_TO,
      subject: title,
      text: (details ?? text) + note,
    });
  }
}

// Comparaison à durée constante, sur des empreintes de même taille.
async function sameSecret(a, b) {
  const digest = (s) => crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  const [x, y] = await Promise.all([digest(a), digest(b)]);
  return crypto.subtle.timingSafeEqual(x, y);
}

function parseAlerts(text) {
  try {
    const report = JSON.parse(text);
    return Array.isArray(report.hits?.hits) && report.hits.hits.length ? report : null;
  } catch {
    return null;
  }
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
    const watchdog = env.WATCHDOG.getByName("wazuh");
    const text = (await request.text()).trim();
    if (text.startsWith("alive:")) {
      const nodes = text.slice("alive:".length).split(/\s+/).filter(Boolean);
      await watchdog.beat(Object.fromEntries(nodes.map((node) => node.split("=")).map(([n, at]) => [n, Number(at) || Date.now()])));
      return new Response(null, { status: 204 });
    }
    const report = parseAlerts(text);
    if (!report) return new Response(null, { status: 400 });
    await watchdog.alerts(report);
    return new Response(null, { status: 204 });
  },
};
