// Copy of the one-pager. English and Dutch are written by hand; German and French are machine-translated
// and say so on the page (`aiNote`). Titles may contain <em> for the highlighted "your".
export const langs = ["en", "nl", "de", "fr"] as const;
export type Lang = (typeof langs)[number];
export const langNames: Record<Lang, string> = { en: "English", nl: "Nederlands", de: "Deutsch", fr: "Français" };

export interface Copy {
  title: string; description: string; aiNote?: string;
  heroTitle: string; lead: string; fine: string;
  store: string; badgeAlt: string; beta: string; betaLink: string;
  rows: { title: string; text: string; alt: string }[];
  duo: { title: string; text: string; alt: string; altOpen: string };
  watch: { title: string; text: string; alt: string };
  glance: { title: string; text: string; alt: string };
  keep: { title: string; text: string; chips: string[] };
  closing: string;
  terms: string; download: string; made: string; langLabel: string;
}

const en: Copy = {
  title: "Rppl: Your Wakeboard Buddy",
  description: "Your Wakeboard Buddy. The native Apple Watch app built for cable parks. Automatically detects your sets, logs your rides straight to Apple Health, and keeps your data entirely on your device. No accounts. No subscriptions.",
  heroTitle: "<em>Your</em> Wakeboard Buddy",
  lead: "The native Apple Watch app built for cable parks. It detects your sets by itself, saves every ride to Apple Health and keeps your data on your device.",
  fine: "No account. No subscription. No tracking.",
  store: "Get on the App Store", badgeAlt: "Download on the App Store", beta: "Or", betaLink: "join the TestFlight beta",
  rows: [
    { title: "Track <em>your</em> sessions", text: "Every park day in one list, with its sets and laps and the totals of your season on top.", alt: "Rppl logbook: totals and a list of park-day sessions with sets and laps" },
    { title: "Analyse <em>your</em> progress", text: "Sets and laps on a timeline, with speed, riding share, distance and water temperature.", alt: "Session detail: sets and laps timeline, speed, riding share, distance and water temperature" },
    { title: "Find <em>your</em> spots", text: "Cable parks nearby, with opening hours and the distance to get there.", alt: "Parks tab: nearby cable parks with opening hours and distance" },
  ],
  duo: { title: "Made for iPhone Duo", text: "Folded, it shows your sessions at a glance. Unfolded, the list and the detail sit side by side.", alt: "Rppl on a folded iPhone Duo: the list of sessions", altOpen: "Rppl on an unfolded iPhone Duo: the session list next to the session detail" },
  watch: { title: "Stay focussed", text: "Start recording when you are ready, the watch does the rest. The app auto-detects starts, stops and wipeouts.", alt: "Apple Watch riding view: distance, cable speed, laps, water temperature and heart rate" },
  glance: { title: "At a glance", text: "The numbers that matter after a session, like cable speed and set count.", alt: "Speed and riding tiles: 45.0 km/h max speed, 31.0 km/h cable speed, 29% riding share" },
  keep: { title: "Yours to keep", text: "View and export your data at any time, to do cool things or to brag about it. It is stored on your phone and in iCloud, not on our servers.",
    chips: ["On your phone", "In your iCloud", "Saved to Apple Health", "Export anytime", "No account", "No subscription", "No ads", "No tracking", "No Rppl server", "Open source"] },
  closing: "Ready for your next set?",
  terms: "Terms & privacy", made: 'Made by <a href="https://dcsbl.nl">DCSBL</a> in the Netherlands', download: "Download app", langLabel: "Language",
};

const nl: Copy = {
  title: "Rppl: Jouw Wakeboard Buddy",
  description: "Jouw Wakeboard Buddy. De native Apple Watch-app voor cableparks. Ziet automatisch je sets, zet je ritten rechtstreeks in Apple Gezondheid en houdt je gegevens volledig op je toestel. Geen account. Geen abonnement.",
  heroTitle: "<em>Jouw</em> Wakeboard Buddy",
  lead: "De native Apple Watch-app voor cableparks. Rppl ziet zelf wanneer je een set rijdt, zet elke rit in Apple Gezondheid en houdt je gegevens op je toestel.",
  fine: "Geen account. Geen abonnement. Geen tracking.",
  store: "Haal hem in de App Store", badgeAlt: "Download in de App Store", beta: "Of", betaLink: "doe mee aan de TestFlight-beta",
  rows: [
    { title: "Houd <em>je</em> sessies bij", text: "Elke parkdag in één lijst, met sets en laps en bovenaan de totalen van je seizoen.", alt: "Rppl-logboek: totalen en een lijst met sessies per parkdag, met sets en laps" },
    { title: "Analyseer <em>je</em> voortgang", text: "Sets en laps op een tijdlijn, met snelheid, rijdeel, afstand en watertemperatuur.", alt: "Sessiedetail: tijdlijn van sets en laps, snelheid, rijdeel, afstand en watertemperatuur" },
    { title: "Vind <em>jouw</em> spots", text: "Cableparks in de buurt, met openingstijden en de afstand ernaartoe.", alt: "Tabblad Parks: cableparks in de buurt met openingstijden en afstand" },
  ],
  duo: { title: "Gemaakt voor iPhone Duo", text: "Dichtgevouwen zie je je sessies in één oogopslag. Opengevouwen staan de lijst en het detail naast elkaar.", alt: "Rppl op een dichtgevouwen iPhone Duo: de lijst met sessies", altOpen: "Rppl op een opengevouwen iPhone Duo: de sessielijst naast het sessiedetail" },
  watch: { title: "Blijf gefocust", text: "Start de opname als je er klaar voor bent, de Watch doet de rest. De app ziet starts, stops en valpartijen vanzelf.", alt: "Rijscherm op de Apple Watch: afstand, kabelsnelheid, laps, watertemperatuur en hartslag" },
  glance: { title: "In één oogopslag", text: "De cijfers die na een sessie tellen, zoals kabelsnelheid en aantal sets.", alt: "Tegels voor snelheid en rijdeel: 45,0 km/u maximaal, 31,0 km/u kabelsnelheid, 29% rijdeel" },
  keep: { title: "Van jou, en dat blijft zo", text: "Bekijk en exporteer je gegevens wanneer je wilt, om gave dingen mee te doen of ermee te pronken. Ze staan op je telefoon en in iCloud, niet op onze servers.",
    chips: ["Op je telefoon", "In je iCloud", "Opgeslagen in Apple Gezondheid", "Altijd te exporteren", "Geen account", "Geen abonnement", "Geen reclame", "Geen tracking", "Geen Rppl-server", "Open source"] },
  closing: "Klaar voor je volgende set?",
  terms: "Voorwaarden & privacy", made: 'Gemaakt door <a href="https://dcsbl.nl">DCSBL</a> in Nederland', download: "Download app", langLabel: "Taal",
};

const de: Copy = {
  title: "Rppl: Dein Wakeboard Buddy",
  description: "Dein Wakeboard Buddy. Die native Apple-Watch-App für Wasserskianlagen. Erkennt deine Sets automatisch, speichert deine Fahrten direkt in Apple Health und behält deine Daten komplett auf deinem Gerät. Kein Konto. Kein Abo.",
  aiNote: "Diese Seite wurde mit KI übersetzt.",
  heroTitle: "<em>Dein</em> Wakeboard Buddy",
  lead: "Die native Apple-Watch-App für Wasserskianlagen. Sie erkennt deine Sets von selbst, speichert jede Fahrt in Apple Health und behält deine Daten auf deinem Gerät.",
  fine: "Kein Konto. Kein Abo. Kein Tracking.",
  store: "Im App Store laden", badgeAlt: "Laden im App Store", beta: "Oder", betaLink: "nimm an der TestFlight-Beta teil",
  rows: [
    { title: "Verfolge <em>deine</em> Sessions", text: "Jeder Parktag in einer Liste, mit Sets und Runden und den Summen deiner Saison oben.", alt: "Rppl-Logbuch: Summen und eine Liste von Parktag-Sessions mit Sets und Runden" },
    { title: "Analysiere <em>deinen</em> Fortschritt", text: "Sets und Runden auf einer Zeitleiste, mit Geschwindigkeit, Fahranteil, Strecke und Wassertemperatur.", alt: "Session-Detail: Zeitleiste mit Sets und Runden, Geschwindigkeit, Fahranteil, Strecke und Wassertemperatur" },
    { title: "Finde <em>deine</em> Spots", text: "Wasserskianlagen in der Nähe, mit Öffnungszeiten und Entfernung.", alt: "Tab Parks: Anlagen in der Nähe mit Öffnungszeiten und Entfernung" },
  ],
  duo: { title: "Gemacht für iPhone Duo", text: "Zugeklappt siehst du deine Sessions auf einen Blick. Aufgeklappt stehen Liste und Detail nebeneinander.", alt: "Rppl auf einem zugeklappten iPhone Duo: die Liste der Sessions", altOpen: "Rppl auf einem aufgeklappten iPhone Duo: die Session-Liste neben dem Session-Detail" },
  watch: { title: "Bleib fokussiert", text: "Starte die Aufnahme, wenn du bereit bist, den Rest macht die Watch. Die App erkennt Starts, Stopps und Stürze automatisch.", alt: "Fahransicht auf der Apple Watch: Strecke, Seilgeschwindigkeit, Runden, Wassertemperatur und Herzfrequenz" },
  glance: { title: "Auf einen Blick", text: "Die Zahlen, die nach einer Session zählen, etwa Seilgeschwindigkeit und Anzahl der Sets.", alt: "Kacheln für Geschwindigkeit und Fahranteil: 45,0 km/h Höchstgeschwindigkeit, 31,0 km/h Seilgeschwindigkeit, 29 % Fahranteil" },
  keep: { title: "Deine Daten bleiben deine", text: "Sieh dir deine Daten jederzeit an und exportiere sie, um coole Dinge damit zu machen oder damit anzugeben. Sie liegen auf deinem Telefon und in iCloud, nicht auf unseren Servern.",
    chips: ["Auf deinem Telefon", "In deiner iCloud", "In Apple Health gespeichert", "Jederzeit exportierbar", "Kein Konto", "Kein Abo", "Keine Werbung", "Kein Tracking", "Kein Rppl-Server", "Open Source"] },
  closing: "Bereit für dein nächstes Set?",
  terms: "Bedingungen & Datenschutz", made: 'Gemacht von <a href="https://dcsbl.nl">DCSBL</a> in den Niederlanden', download: "App laden", langLabel: "Sprache",
};

const fr: Copy = {
  title: "Rppl : Ton Wakeboard Buddy",
  description: "Ton Wakeboard Buddy. L'app native pour Apple Watch conçue pour les câbles de wakeboard. Détecte tes sets automatiquement, enregistre tes sessions dans Santé et garde tes données sur ton appareil. Sans compte. Sans abonnement.",
  aiNote: "Cette page a été traduite par une IA.",
  heroTitle: "<em>Ton</em> Wakeboard Buddy",
  lead: "L'app native pour Apple Watch conçue pour les câbles de wakeboard. Elle détecte tes sets toute seule, enregistre chaque session dans Santé et garde tes données sur ton appareil.",
  fine: "Sans compte. Sans abonnement. Sans suivi.",
  store: "Télécharger sur l'App Store", badgeAlt: "Télécharger dans l'App Store", beta: "Ou", betaLink: "rejoins la bêta TestFlight",
  rows: [
    { title: "Suis <em>tes</em> sessions", text: "Chaque jour de câble dans une seule liste, avec ses sets et ses tours, et les totaux de ta saison en haut.", alt: "Journal Rppl : totaux et liste de sessions par jour de câble avec sets et tours" },
    { title: "Analyse <em>tes</em> progrès", text: "Sets et tours sur une frise, avec vitesse, part de ride, distance et température de l'eau.", alt: "Détail d'une session : frise des sets et tours, vitesse, part de ride, distance et température de l'eau" },
    { title: "Trouve <em>tes</em> spots", text: "Les câbles près de chez toi, avec leurs horaires d'ouverture et la distance.", alt: "Onglet Parcs : câbles à proximité avec horaires d'ouverture et distance" },
  ],
  duo: { title: "Pensé pour l'iPhone Duo", text: "Plié, il montre tes sessions d'un coup d'œil. Déplié, la liste et le détail se côtoient.", alt: "Rppl sur un iPhone Duo plié : la liste des sessions", altOpen: "Rppl sur un iPhone Duo déplié : la liste des sessions à côté du détail" },
  watch: { title: "Reste concentré", text: "Lance l'enregistrement quand tu es prêt, la montre fait le reste. L'app détecte départs, arrêts et chutes toute seule.", alt: "Vue de ride sur l'Apple Watch : distance, vitesse du câble, tours, température de l'eau et fréquence cardiaque" },
  glance: { title: "D'un coup d'œil", text: "Les chiffres qui comptent après une session, comme la vitesse du câble et le nombre de sets.", alt: "Tuiles de vitesse et de ride : 45,0 km/h max, 31,0 km/h au câble, 29 % de ride" },
  keep: { title: "À toi, pour de bon", text: "Consulte et exporte tes données quand tu veux, pour en faire des choses sympas ou t'en vanter. Elles restent sur ton téléphone et dans iCloud, pas sur nos serveurs.",
    chips: ["Sur ton téléphone", "Dans ton iCloud", "Enregistré dans Santé", "Export à tout moment", "Sans compte", "Sans abonnement", "Sans pub", "Sans suivi", "Sans serveur Rppl", "Open source"] },
  closing: "Prêt pour ton prochain set ?",
  terms: "Conditions & confidentialité", made: 'Fait par <a href="https://dcsbl.nl">DCSBL</a> aux Pays-Bas', download: "Télécharger", langLabel: "Langue",
};

export const copy: Record<Lang, Copy> = { en, nl, de, fr };
