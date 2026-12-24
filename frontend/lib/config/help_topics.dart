/// Questions and answers on the Help page. Keep them in step with the order,
/// payment and refund rules, and with the button names they mention.
class HelpTopic {
  const HelpTopic(this.question, this.answer, {this.keywords = ''});

  final String question;
  final String answer;

  /// Extra words people search for that the text does not contain.
  final String keywords;

  /// True when every word typed appears somewhere in this topic.
  bool matches(String query) {
    final text = '$question $answer $keywords'.toLowerCase();
    return query
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .every(text.contains);
  }
}

class HelpSection {
  const HelpSection(this.title, this.topics);

  final String title;
  final List<HelpTopic> topics;
}

const _collect = HelpTopic(
  'How do I collect my prints?',
  'Go to the print station you chose and enter your release code.',
  keywords: 'otp pickup station keypad',
);
const _refund = HelpTopic(
  'How do I cancel and get a refund?',
  'Open the order and choose Cancel Order & Request Refund. You can cancel until printing starts.',
  keywords: 'money back',
);
const _unconfirmed = HelpTopic(
  'Payment not confirmed',
  'Use Check payment status on your order before paying again.',
  keywords: 'failed deducted debited pending money upi',
);
const _files = HelpTopic(
  'Which files can I print?',
  'PDF, Word (.docx), JPG and PNG. If a Word layout looks wrong, export it as a PDF.',
  keywords: 'format type document photo image doc jpeg upload',
);

/// Shown as quick searches under the search box.
const commonHelpTopics = [_files, _collect, _unconfirmed, _refund];

const helpSections = [
  HelpSection('Start here', [
    HelpTopic(
      'Upload your files',
      'Choose files from your device, or scan pages with the Android app.',
      keywords: 'camera scan add document',
    ),
    HelpTopic(
      'Review print settings',
      'Set copies, colour, sides and page ranges.',
      keywords: 'color duplex double single sided black white orientation a4',
    ),
    HelpTopic(
      'Review and pay',
      'Choose a department, then check your files and the total.',
      keywords: 'price cost checkout',
    ),
    _collect,
  ]),
  HelpSection('Files and printing', [
    _files,
    HelpTopic(
      'Can I mix colour and black and white?',
      'No. Place a separate order for each.',
      keywords: 'color b&w',
    ),
    HelpTopic(
      'Why is double-sided unavailable?',
      'The printer in that department prints single-sided only. Choose another department.',
      keywords: 'duplex 2-sided both sides',
    ),
    HelpTopic(
      'How long are my files kept?',
      'Unpaid files are removed after 24 hours. Paid files stay until your order is printed or cancelled.',
      keywords: 'privacy delete storage expire',
    ),
  ]),
  HelpSection('Orders and refunds', [
    HelpTopic(
      'Where is my release code?',
      'Open the account menu, choose My Print Orders and open the order. An expired code is renewed there.',
      keywords: 'otp lost forgot new invoice',
    ),
    _unconfirmed,
    _refund,
    HelpTopic(
      'What if only some pages print?',
      'You are refunded for the pages that did not print.',
      keywords: 'partial missing jam failed stuck paper',
    ),
    HelpTopic(
      'Can I change the printer after paying?',
      'No. Cancel the order for a refund, then place a new one.',
      keywords: 'department station wrong',
    ),
    HelpTopic(
      'Unable to connect',
      'Check your internet connection or verify campus network access.',
      keywords: 'offline wifi network error loading',
    ),
  ]),
];
