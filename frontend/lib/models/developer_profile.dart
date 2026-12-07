/// Published team credits from https://achuppori.vercel.app/about.
class DeveloperProfile {
  const DeveloperProfile({
    required this.name,
    required this.role,
    this.githubUrl,
    this.email,
    required this.imageAsset,
    this.portraitZoom = 1,
    this.portraitFocusY = -0.6,
  });

  final String name;
  final String role;
  final String? githubUrl;
  final String? email;
  final String imageAsset;
  // Zoom and focal position keep each face inside the circular frame.
  final double portraitZoom;
  final double portraitFocusY;
}

// Email links come from the reference site; GitHub links are matched against
// repository contributors and their current profiles (including renamed accounts).
// Immanuel has no matching contributor entry, so his GitHub link is pending.
// The first member has no contact because the source repeats another member's email.
// Bundled portraits keep the team visible offline.
const achupporiDevelopers = <DeveloperProfile>[
  DeveloperProfile(
    name: "Muthuramalingam",
    role: "Backend & API Architect",
    imageAsset: "assets/images/developers/muthu.webp",
    githubUrl: "https://github.com/muthukumar9360",
  ),
  DeveloperProfile(
    name: "Ram Prasath",
    role: "Backend & API Architect",
    imageAsset: "assets/images/developers/ram.webp",
    portraitZoom: 0.94,
    portraitFocusY: 0,
    githubUrl: "https://github.com/RamPrasathM-2005",
    email: "ramprasath@achuppori.com",
  ),
  DeveloperProfile(
    name: "Immanuel",
    role: "Backend & API Architect",
    imageAsset: "assets/images/developers/immanuel.webp",
    email: "immanuel@achuppori.com",
  ),
  DeveloperProfile(
    name: "Hari Muthu Ganesh",
    role: "Full-Stack & Systems Engineer",
    imageAsset: "assets/images/developers/hari.webp",
    portraitZoom: 1.4,
    portraitFocusY: -0.7,
    githubUrl: "https://github.com/HariMuthuGanesh",
    email: "hariganesh260@gmail.com",
  ),
  DeveloperProfile(
    name: "Dhariq Anvar",
    role: "Web & Mobile UI Engineer",
    imageAsset: "assets/images/developers/dhariq.jpg",
    portraitZoom: 4.2,
    portraitFocusY: -0.44,
    githubUrl: "https://github.com/dhariqanvar-7",
    email: "dhariqanvar76@gmail.com",
  ),
  DeveloperProfile(
    name: "Samuel",
    role: "Human-Machine Interface Engineer",
    imageAsset: "assets/images/developers/samuel.webp",
    githubUrl: "https://github.com/rsamuel1729-png",
    portraitZoom: 0.94,
    portraitFocusY: 0,
    email: "24104092@nec.edu.in",
  ),
  DeveloperProfile(
    name: "Syed Sufyan",
    role: "Payment Gateway & Billing",
    imageAsset: "assets/images/developers/syed.webp",
    githubUrl: "https://github.com/Syed-git-07",
    portraitZoom: 0.92,
    portraitFocusY: 0,
    email: "syedsufyanpersonal@gmail.com",
  ),
  DeveloperProfile(
    name: "Afzal Ali",
    role: "Database Architect & Engineering",
    imageAsset: "assets/images/developers/afzal.webp",
    githubUrl: "https://github.com/afzalali07",
    email: "afzalalikah@gmail.com",
  ),
  DeveloperProfile(
    name: "Hariharasudhan",
    role: "Cryptography & Security Engineer",
    imageAsset: "assets/images/developers/sudhan.webp",
    githubUrl: "https://github.com/Sudhan3318",
    portraitZoom: 0.92,
    portraitFocusY: 0,
    email: "24104120@nec.edu.in",
  ),
  DeveloperProfile(
    name: "Vignesh Dharshan",
    role: "Logo & Brand Identity Designer",
    imageAsset: "assets/images/developers/dharshan.webp",
    githubUrl: "https://github.com/VIGNESHDHARSHAN",
    portraitZoom: 0.94,
    portraitFocusY: 0,
    email: "vdvigneshdharshan@gmail.com",
  ),
];
