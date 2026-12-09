enum EntryStatus { eligible, alreadyCheckedIn, notRegistered }

class AttendeeModel {
  final String? id;
  final String? name;
  final String? phone;
  final String? ticketType; // e.g. "Delegate", "Guest", "VIP"
  final String? qrCode;
  final EntryStatus? status;
  final String? photoUrl;

  const AttendeeModel({
    this.id,
    this.name,
    this.phone,
    this.ticketType,
    this.qrCode,
    this.status,
    this.photoUrl,
  });
}
