/// Presentation aliases only. Recording IDs and saved research names stay intact.
String parkingAreaLabel(String id, [String fallback = 'Parking area']) =>
    id == 'chad' || id.startsWith('chad-')
    ? 'Parking Area A'
    : id == 'overhead' || id.startsWith('overhead-')
    ? 'Parking Area B'
    : fallback;

String parkingAreaView(String id) => id == 'chad'
    ? 'Angled camera view'
    : id == 'overhead'
    ? 'Top-down camera view'
    : 'Mapped parking area';

String recordingLabel(String id, [String fallback = 'Recording']) {
  if (RegExp(r'^chad-[1-4]$').hasMatch(id)) {
    return 'Parking Area A · Recording ${id.substring(5)}';
  }
  if (id == 'overhead-1') return 'Parking Area B · Recording 1';
  return fallback;
}
