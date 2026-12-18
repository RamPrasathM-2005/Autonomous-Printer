/// Published team credits from https://achuppori.vercel.app/about.
class DeveloperProfile {
  const DeveloperProfile({
    required this.name,
    required this.role,
    this.githubUrl,
    this.email,
    required this.imageAsset,
    required this.team,
    required this.summary,
    required this.skills,
    this.portrait = const PortraitCrop(0.5, 0.5, 1),
  });

  final String name;
  final String role;
  final String? githubUrl;
  final String? email;
  final String imageAsset;
  final String team;
  final String summary;
  final List<String> skills;
  final PortraitCrop portrait;
}

/// Square region of a photo shown in the badge's circular frame.
/// Every value is a fraction of the photo's width, including [centerY].
class PortraitCrop {
  const PortraitCrop(this.centerX, this.centerY, this.span);

  final double centerX;
  final double centerY;
  final double span;
}

// Email links come from the reference site; GitHub links are matched against
// repository contributors and their current profiles (including renamed accounts).
// Immanuel has no matching contributor entry, so his GitHub link is pending.
// Muthuramalingam has no email because the source repeats another member's.
// Missing contacts stay null and appear as inactive entries on the badge.
// Bundled portraits keep the team visible offline.
const achupporiDevelopers = <DeveloperProfile>[
  DeveloperProfile(
    name: "Muthuramalingam",
    role: "Backend & API Architect",
    imageAsset: "assets/images/developers/muthu.webp",
    team: "Backend",
    summary:
        "Builds the APIs that carry every print order from upload to release.",
    skills: ["REST APIs", "Order flow"],
    portrait: PortraitCrop(0.37, 0.41, 0.7),
    githubUrl: "https://github.com/muthukumar9360",
  ),
  DeveloperProfile(
    name: "Ram Prasath",
    role: "Backend & API Architect",
    imageAsset: "assets/images/developers/ram.webp",
    team: "Backend",
    summary:
        "Shapes the services that keep orders, stations and printers in step.",
    skills: ["Services", "Integrations"],
    portrait: PortraitCrop(0.475, 0.43, 0.8),
    githubUrl: "https://github.com/RamPrasathM-2005",
    email: "ramprasath@achuppori.com",
  ),
  DeveloperProfile(
    name: "Immanuel",
    role: "Backend & API Architect",
    imageAsset: "assets/images/developers/immanuel.webp",
    team: "Backend",
    summary: "Designs dependable server logic for busy print stations.",
    skills: ["API design", "Reliability"],
    portrait: PortraitCrop(0.51, 0.43, 0.68),
    email: "immanuel@achuppori.com",
  ),
  DeveloperProfile(
    name: "Hari Muthu Ganesh",
    role: "Full-Stack & Systems Engineer",
    imageAsset: "assets/images/developers/hari.webp",
    team: "Systems",
    summary: "Connects the app, server and printers into one working system.",
    skills: ["Full stack", "Deployment"],
    portrait: PortraitCrop(0.467, 0.625, 0.8),
    githubUrl: "https://github.com/HariMuthuGanesh",
    email: "hariganesh260@gmail.com",
  ),
  DeveloperProfile(
    name: "Dhariq Anvar",
    role: "Web & Mobile UI Engineer",
    imageAsset: "assets/images/developers/dhariq.jpg",
    team: "Interface",
    summary: "Crafts clear, responsive screens for web and mobile printing.",
    skills: ["Web UI", "Mobile UI"],
    portrait: PortraitCrop(0.48, 0.47, 0.25),
    githubUrl: "https://github.com/dhariqanvar-7",
    email: "dhariqanvar76@gmail.com",
  ),
  DeveloperProfile(
    name: "Samuel",
    role: "Human-Machine Interface Engineer",
    imageAsset: "assets/images/developers/samuel.webp",
    team: "Interaction",
    summary:
        "Makes the print station simple to use, from code entry to collection.",
    skills: ["Station UI", "Usability"],
    portrait: PortraitCrop(0.49, 0.64, 0.98),
    githubUrl: "https://github.com/rsamuel1729-png",
    email: "24104092@nec.edu.in",
  ),
  DeveloperProfile(
    name: "Syed Sufyan",
    role: "Payment Gateway & Billing",
    imageAsset: "assets/images/developers/syed.webp",
    team: "Payments",
    summary: "Keeps checkout, receipts and refunds accurate and on time.",
    skills: ["Checkout", "Billing"],
    portrait: PortraitCrop(0.54, 0.36, 0.72),
    githubUrl: "https://github.com/Syed-git-07",
    email: "syedsufyanpersonal@gmail.com",
  ),
  DeveloperProfile(
    name: "Afzal Ali",
    role: "Database Architect & Engineering",
    imageAsset: "assets/images/developers/afzal.webp",
    team: "Data",
    summary: "Structures the data behind every order, payment and report.",
    skills: ["Data modelling", "Queries"],
    githubUrl: "https://github.com/afzalali07",
    email: "afzalalikah@gmail.com",
  ),
  DeveloperProfile(
    name: "Hariharasudhan",
    role: "Cryptography & Security Engineer",
    imageAsset: "assets/images/developers/sudhan.webp",
    team: "Security",
    summary: "Protects accounts, documents and release codes.",
    skills: ["Encryption", "Access control"],
    portrait: PortraitCrop(0.48, 0.4, 0.78),
    githubUrl: "https://github.com/Sudhan3318",
    email: "24104120@nec.edu.in",
  ),
  DeveloperProfile(
    name: "Vignesh Dharshan",
    role: "Logo & Brand Identity Designer",
    imageAsset: "assets/images/developers/dharshan.webp",
    team: "Brand",
    summary: "Created the Achuppori logo and the visual identity around it.",
    skills: ["Logo design", "Identity"],
    githubUrl: "https://github.com/VIGNESHDHARSHAN",
    email: "vdvigneshdharshan@gmail.com",
  ),
];
