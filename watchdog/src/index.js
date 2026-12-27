// Veilleur : Wazuh lui envoie un signe de vie toutes les 5 min. S'il se tait, un e-mail part.
// Il tourne chez Cloudflare, donc il survit à une panne du cluster entier.
import { DurableObject } from "cloudflare:workers";

const MINUTE = 60_000;
const REMINDER = 24 * 60 * MINUTE;
const MAIL_RETRY = 5 * MINUTE;

const paris = (ms) =>
  new Date(ms).toLocaleString("fr-FR", { timeZone: "Europe/Paris", dateStyle: "short", timeStyle: "short" });

export class Watchdog extends DurableObject {
  // Chaque signe de vie repousse l'alarme : elle ne sonne donc que si Wazuh se tait.
  async beat() {
    const { storage } = this.ctx;
    const now = Date.now();
    await storage.put("lastBeat", now);
    await storage.setAlarm(now + this.env.SILENCE_MINUTES * MINUTE);

    if (await storage.get("alerted")) {
      await this.mail("Wazuh est de retour", `Les signes de vie ont repris le ${paris(now)}.`);
      await storage.delete("alerted");
    }
  }

  async alarm() {
    const { storage } = this.ctx;
    const lastBeat = await storage.get("lastBeat");
    let next = REMINDER;
    try {
      // Noté avant l'envoi : un signe de vie qui arrive pendant celui-ci annoncera bien le retour.
      await storage.put("alerted", true);
      await this.mail(
        "Wazuh ne répond plus",
        `Dernier signe de vie : ${paris(lastBeat)}.\n\n` +
          "Wazuh, l'un des nœuds, son agent ou le réseau est en panne. Tant que cela dure, aucune " +
          "alerte de sécurité n'est garantie.\n\n" +
          "À regarder : kubectl get nodes, puis kubectl -n wazuh get pods.\n\n" +
          "Rappel dans 24 h si rien ne change.",
      );
    } catch (error) {
      console.error("E-mail non envoyé", error);
      next = MAIL_RETRY;
    }
    // Un signe de vie arrivé entre-temps a déjà réglé la prochaine alarme.
    if ((await storage.get("lastBeat")) === lastBeat) await storage.setAlarm(Date.now() + next);
  }

  async mail(subject, text) {
    await this.env.EMAIL.send({
      from: { email: this.env.MAIL_FROM, name: "Veilleur" },
      to: this.env.MAIL_TO,
      subject,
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
    await env.WATCHDOG.getByName("wazuh").beat();
    return new Response(null, { status: 204 });
  },
};
