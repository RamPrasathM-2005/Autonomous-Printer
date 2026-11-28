import 'package:frontend/models/print_server.dart';

PrintServer readyStation() => PrintServer.fromJson({
  'id': 'ready-station',
  'name': 'Library',
  'status': 'ONLINE',
  'printers': [
    {
      'id': 'printer',
      'cups_printer_name': 'queue',
      'display_name': 'Library printer',
      'is_active': true,
      'is_enabled': true,
      'state': 'READY',
    },
  ],
});
