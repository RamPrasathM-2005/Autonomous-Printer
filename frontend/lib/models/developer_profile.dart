/// Team credits shown on the About page.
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
    role: "Software Backend Engineer",
    imageAsset: "assets/images/developers/muthu.webp",
    team: "Backend",
    summary:
        "Builds the server APIs that take every order from upload to print.",
    skills: ["REST APIs", "Order flow"],
    portrait: PortraitCrop(0.37, 0.41, 0.7),
    githubUrl: "https://github.com/muthukumar9360",
  ),
  DeveloperProfile(
    name: "Ram Prasath",
    role: "Software Backend Engineer",
    imageAsset: "assets/images/developers/ram.webp",
    team: "Backend",
    summary: "Builds the backend services that connect orders, payments and print stations.",
    skills: ["Services", "Integrations"],
    portrait: PortraitCrop(0.475, 0.43, 0.8),
    githubUrl: "https://github.com/RamPrasathM-2005",
    email: "ramprasath@achuppori.com",
  ),
  DeveloperProfile(
    name: "Immanuel",
    role: "Agent Support Developer",
    imageAsset: "assets/images/developers/immanuel.webp",
    team: "Print Agent",
    summary:
        "Supports the print agent and helps keep every station ready to print.",
    skills: ["Agent support", "Testing"],
    portrait: PortraitCrop(0.51, 0.43, 0.68),
    email: "immanuel@achuppori.com",
  ),
  DeveloperProfile(
    name: "Hari Muthu Ganesh",
    role: "Full-Stack & Print Systems Engineer",
    imageAsset: "assets/images/developers/hari.webp",
    team: "Systems",
    summary: "Builds across the mobile app, website and server, and connects them to the printers.",
    skills: ["Full stack", "Mobile", "Print agent"],
    portrait: PortraitCrop(0.467, 0.625, 0.8),
    githubUrl: "https://github.com/HariMuthuGanesh",
    email: "hariganesh260@gmail.com",
  ),
  DeveloperProfile(
    name: "Dhariq Anvar",
    role: "Print Station Interface Developer",
    imageAsset: "assets/images/developers/dhariq.jpg",
    team: "Print Station",
    summary: "Shapes the station screen where users enter their code and collect their prints.",
    skills: ["Station UI", "Usability"],
    portrait: PortraitCrop(0.48, 0.47, 0.25),
    githubUrl: "https://github.com/dhariqanvar-7",
    email: "dhariqanvar76@gmail.com",
  ),
  DeveloperProfile(
    name: "Samuel",
    role: "Print Agent Developer",
    imageAsset: "assets/images/developers/samuel.webp",
    team: "Print Agent",
    summary:
        "Develops the agent that turns a release code into a printed document.",
    skills: ["Print agent", "Raspberry Pi"],
    portrait: PortraitCrop(0.49, 0.64, 0.98),
    githubUrl: "https://github.com/rsamuel1729-png",
    email: "24104092@nec.edu.in",
  ),
  DeveloperProfile(
    name: "Syed Sufyan",
    role: "Payment & Frontend Engineer",
    imageAsset: "assets/images/developers/syed.webp",
    team: "Payments",
    summary:
        "Builds the app screens and the checkout, receipt and refund flow.",
    skills: ["Payments", "Frontend"],
    portrait: PortraitCrop(0.54, 0.36, 0.72),
    githubUrl: "https://github.com/Syed-git-07",
    email: "syedsufyanpersonal@gmail.com",
  ),
  DeveloperProfile(
    name: "Afzal Ali",
    role: "Print Database Engineer",
    imageAsset: "assets/images/developers/afzal.webp",
    team: "Data",
    summary:
        "Designs the database behind every print order, payment and report.",
    skills: ["Database design", "Queries"],
    githubUrl: "https://github.com/afzalali07",
    email: "afzalalikah@gmail.com",
  ),
  DeveloperProfile(
    name: "Hariharasudhan",
    role: "Print Agent Security Engineer",
    imageAsset: "assets/images/developers/sudhan.webp",
    team: "Security",
    summary: "Secures the link between the server and print agent, and protects release codes.",
    skills: ["Agent security", "Encryption"],
    portrait: PortraitCrop(0.48, 0.4, 0.78),
    githubUrl: "https://github.com/Sudhan3318",
    email: "24104120@nec.edu.in",
  ),
  DeveloperProfile(
    name: "Vignesh Dharshan",
    role: "Job Orchestration Engineer",
    imageAsset: "assets/images/developers/dharshan.webp",
    team: "Print Jobs",
    summary: "Coordinates every print job, from the queue to the right printer, until it is done.",
    skills: ["Job queues", "Print routing"],
    githubUrl: "https://github.com/VIGNESHDHARSHAN",
    email: "vdvigneshdharshan@gmail.com",
  ),
];
