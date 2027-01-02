// Veilleur : chaque minute, Wazuh lui envoie la liste des nœuds vivants et, s'il y en a, les signes
// d'intrusion et les alertes importantes. Toutes les 10 minutes, le contrôle du cluster lui envoie
// les problèmes trouvés : disques, mémoire, applications, sauvegardes. Il prévient sur Discord et par e-mail.
// Il tourne chez Cloudflare, donc il survit à une panne du cluster entier.
import { DurableObject } from "cloudflare:workers";
import { describeAlerts, describeDown, describeNoCheckup, describeProblems, describeSilence, describeSolved, names, dateTime, time } from "./messages.js";
import { sendDiscord } from "./discord.js";

const MINUTE = 60_000;
const REMINDER = 24 * 60 * MINUTE;
const RETRY = 5 * MINUTE;
// Un nœud doit manquer deux fois de suite : au retour de Wazuh, la première liste est incomplète.
const MISSES = 2;
// Wazuh renvoie une même alerte pendant 20 minutes au plus : au-delà, inutile de s'en souvenir.
const REMEMBER = 60 * MINUTE;

// Ce qui est commun aux deux veilles : s'inquiéter d'un silence, et envoyer chaque message une fois.
// Chacune redéfinit `silence`, le message à envoyer quand plus rien n'arrive.
class Sentinel extends DurableObject {
  async load() {
    return { lastBeat: 0, silent: false, pending: [], ...(await this.ctx.storage.get("state")) };
  }

  // Chaque signe de vie repousse l'alarme : elle ne sonne donc que si plus rien n'arrive.
  async alive(state, minutes) {
    const now = Date.now();
    state.silent = false;
    state.lastBeat = now;
    await this.ctx.storage.put("state", state);
    await this.ctx.storage.setAlarm(now + minutes * MINUTE);
    await this.deliver();
  }

  async alarm() {
    const { storage } = this.ctx;
    const state = await this.load();
    const { lastBeat } = state;
    // Une alarme rejouée pour un message non parti ne doit pas en ajouter un second.
    if (!state.pending.some((message) => message.silence)) this.queue(state, { ...this.silence(state), silence: true });
    state.silent = true;
    await storage.put("state", state);
    const delivered = await this.deliver();
    // Un signe de vie arrivé entre-temps a déjà réglé la prochaine alarme.
    if ((await this.load()).lastBeat === lastBeat) await storage.setAlarm(Date.now() + (delivered ? REMINDER : RETRY));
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

export class Watchdog extends Sentinel {
  // `alive` associe chaque nœud vivant à l'heure de son dernier événement.
  async beat(alive) {
    const now = Date.now();
    const state = await this.load();
    const { NODES, SILENCE_MINUTES } = this.env;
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
    await this.alive(state, SILENCE_MINUTES);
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

  async load() {
    return { down: [], misses: {}, seen: {}, reported: {}, ...(await super.load()) };
  }

  silence({ lastBeat, down }) {
    return describeSilence(lastBeat, down);
  }
}

export class Checkup extends Sentinel {
  // `problems` : tout ce qui ne va pas maintenant. `unchanged` : ce dont le contrôle ne peut rien
  // dire de nouveau, qui reste donc dans son état précédent.
  async report({ problems, unchanged }) {
    const now = Date.now();
    const state = await this.load();
    const { open } = state;
    if (state.silent) {
      this.queue(state, { good: true, title: "Le contrôle du cluster est de retour", text: `Silence depuis le ${dateTime(state.lastBeat)}.` });
    }

    const found = new Set([...problems.map(({ id }) => id), ...unchanged]);
    const solved = Object.values(open).filter(({ id }) => !found.has(id));
    for (const { id } of solved) delete open[id];

    // On prévient pour un problème nouveau, aggravé, ou déjà signalé il y a un jour.
    const due = [];
    for (const problem of problems) {
      const known = open[problem.id];
      const worse = known?.level === "warning" && problem.level === "urgent";
      const notify = !known || worse || now - known.told >= REMINDER - RETRY;
      open[problem.id] = {
        ...problem,
        level: known?.level === "urgent" ? "urgent" : problem.level,
        since: known?.since ?? now,
        told: notify ? now : known.told,
      };
      if (notify) due.push({ ...open[problem.id], reminder: Boolean(known) && !worse });
    }
    if (due.length) this.queue(state, describeProblems(due));
    if (solved.length) this.queue(state, describeSolved(solved));
    await this.alive(state, this.env.CHECKUP_SILENCE_MINUTES);
  }

  async load() {
    return { open: {}, ...(await super.load()) };
  }

  silence({ lastBeat }) {
    return describeNoCheckup(lastBeat);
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

const LEVELS = ["warning", "urgent"];
const isText = (value) => typeof value === "string" && value.length > 0;

function parseCheckup(text) {
  try {
    const { problems, unchanged } = JSON.parse(text);
    const valid =
      problems.every(({ id, level, title, text }) => [id, title, text].every(isText) && LEVELS.includes(level)) &&
      unchanged.every(isText);
    return valid ? { problems, unchanged } : null;
  } catch {
    return null;
  }
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (request.method !== "POST" || !["/beat", "/checkup"].includes(pathname)) {
      return new Response(null, { status: 404 });
    }
    const sent = request.headers.get("Authorization") ?? "";
    if (!env.TOKEN || !(await sameSecret(sent, `Bearer ${env.TOKEN}`))) {
      return new Response(null, { status: 401 });
    }
    const text = (await request.text()).trim();
    if (pathname === "/checkup") {
      const report = parseCheckup(text);
      if (!report) return new Response(null, { status: 400 });
      await env.CHECKUP.getByName("checkup").report(report);
      return new Response(null, { status: 204 });
    }
    const watchdog = env.WATCHDOG.getByName("wazuh");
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
