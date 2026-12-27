// Rédaction des messages : `text` et `logs` vont sur Discord, `details` par e-mail.
const LEVELS = { critical: "Critique", high: "Élevé", medium: "Moyen", low: "Faible", informational: "Information" };
const SEVERITY = Object.keys(LEVELS);
const LOG_LINES = 3;

const format = (options) => (at) => new Date(at).toLocaleString("fr-FR", { timeZone: "Europe/Paris", ...options });
export const time = format({ timeStyle: "short" });
const dateTime = format({ dateStyle: "short", timeStyle: "medium" });

export const names = (nodes) => (nodes.length > 1 ? `${nodes.slice(0, -1).join(", ")} et ${nodes.at(-1)}` : nodes[0]);
const cut = (text, max) => (text.length > max ? `${text.slice(0, max)}…` : text);

export function describeDown(lost, seen, alive) {
  const last = lost.map((node) => `${node} : dernier événement ${seen[node] ? `à ${time(seen[node])}` : "inconnu"}.`);
  const others = alive.length ? `Toujours là : ${names(alive)}.` : "Plus aucun nœud ne répond.";
  const text = [...last, others].join("\n");
  return {
    title: `${names(lost)} ne répond${lost.length > 1 ? "ent" : ""} plus`,
    text,
    details:
      `${text}\n\nEst-ce la machine, ou seulement l'agent Wazuh ?\n\n  kubectl get nodes\n\n` +
      "- NotReady : la machine ou son réseau est en panne. Regarder la console de l'hébergeur.\n" +
      "- Ready : c'est l'agent. Sur le nœud : sudo systemctl status wazuh-agent",
    urgent: true,
  };
}

export function describeSilence(lastBeat, down) {
  const text =
    `Dernier signe de vie à ${time(lastBeat)}. Wazuh, sgp2 ou tout le cluster est en panne : ` +
    `aucune alerte n'est garantie.${down.length ? `\nDéjà absent avant : ${names(down)}.` : ""}`;
  return {
    title: "Wazuh ne répond plus",
    text,
    details:
      `${text}\n\n  kubectl get nodes\n  kubectl -n wazuh get pods\n\n` +
      "- La première commande échoue : master ou tout le cluster est en panne.\n" +
      "- sgp2 est NotReady : Wazuh est tombé avec lui.\n" +
      "- Tout est Ready : regarder les pods de Wazuh.",
    urgent: true,
    silence: true,
  };
}

// Événements bruts, sans règle Wazuh : titre, et s'il faut faire sonner le téléphone.
const EVENTS = {
  "logged-in": ["Connexion SSH inhabituelle", true],
  "user-created": ["Compte créé", true],
  "user-deleted": ["Compte supprimé", true],
  "user-added-to-group": ["Compte ajouté à un groupe d'administration", true],
  "password-changed": ["Mot de passe changé", true],
  "authentication-failure": ["Échec de connexion", false],
};

function classify({ wazuh, event, file, process }) {
  const node = wazuh.agent?.name ?? "?";
  if (wazuh.rule) {
    const { level, title } = wazuh.rule;
    return { node, heading: `${LEVELS[level] ?? level} · ${node} · ${title}`, urgent: level === "critical", rank: SEVERITY.indexOf(level) };
  }
  let [title, urgent] = EVENTS[event?.action] ?? [`Événement ${event?.action ?? "inconnu"}`, true];
  if (file?.path?.includes("/.ssh/")) [title, urgent] = ["Clés SSH autorisées modifiées", true];
  else if (event?.action === "authentication-failure" && process?.name === "sudo") title = "sudo refusé";
  return { node, heading: `${title} · ${node}`, urgent, rank: urgent ? 0 : 2 };
}

// Les alertes identiques d'un même nœud sont réunies, la plus grave d'abord.
function group(hits) {
  const groups = new Map();
  for (const { _source: source } of hits) {
    const kind = classify(source);
    if (!groups.has(kind.heading)) groups.set(kind.heading, { ...kind, events: [] });
    groups.get(kind.heading).events.push({ ...source, at: Date.parse(source["@timestamp"]) });
  }
  for (const { events } of groups.values()) events.sort((a, b) => a.at - b.at);
  return [...groups.values()].sort((a, b) => a.rank - b.rank);
}

function facts({ events }) {
  const all = (read) => [...new Set(events.map(read).flat().filter(Boolean).map(String))].slice(0, 5).join(", ");
  const [first, last] = [events[0].at, events.at(-1).at];
  const technique = events[0].wazuh.rule?.mitre?.technique;
  return [
    ["Quand", `${events.length} fois, ${time(first) === time(last) ? "" : `de ${time(first)} `}à ${time(last)}`],
    ["Compte", all((e) => e.user?.target?.name ?? e.user?.name)],
    ["Groupe", all((e) => e.group?.name)],
    ["Par", all((e) => e.user?.target?.name && e.user.name)],
    ["Depuis", all((e) => e.source?.ip)],
    ["Commande", cut(all((e) => e.process?.command_line), 200)],
    ["Fichier", cut(all((e) => e.file?.path), 200)],
    ["Technique", [technique?.name].flat().filter(Boolean).map((name, i) => `${name} (${[technique.id].flat()[i]})`).join(", ")],
  ].filter(([, value]) => value);
}

export function describeAlerts({ url, hits, truncated }) {
  const groups = group(hits);
  const more = truncated ? ["Il y en a d'autres, à voir dans Wazuh."] : [];
  const single = groups.length === 1;

  const text = groups.map((g) => {
    const lines = facts(g).filter(([label]) => label !== "Technique").map(([label, value]) => `${label} : ${value}`);
    return single ? lines.join("\n") : `${g.heading}\n${lines.join(" · ")}`;
  });
  const journal = (g) =>
    g.events.slice(-LOG_LINES).map((e) => `[${dateTime(e.at)}] ${cut(e.event?.original ?? "(pas de journal)", 600)}`).join("\n");
  const details = groups.map((g) =>
    [g.heading, ...facts(g).map(([label, value]) => `- ${label} : ${value}`), "", "Journal :", journal(g)].join("\n"),
  );

  return {
    title: single ? cut(groups[0].heading, 150) : `${hits.length} alertes · ${names([...new Set(groups.map(({ node }) => node))])}`,
    text: [...text, ...more].join("\n\n"),
    details: [...details, ...more, ...(url ? [`Ouvrir Wazuh : ${url}`] : [])].join("\n\n"),
    // Avec plusieurs natures d'alertes, il n'y a pas la place de montrer aussi le journal.
    logs: single ? journal(groups[0]) : "",
    urgent: groups.some(({ urgent }) => urgent),
    url,
  };
}
