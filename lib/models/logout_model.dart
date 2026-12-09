
import 'dart:convert';

LogoutModel logoutModelFromJson(String str) =>
    LogoutModel.fromJson(json.decode(str));

String logoutModelToJson(LogoutModel data) =>
    json.encode(data.toJson());

class LogoutModel {
  final bool? status;
  final String? message;

  const LogoutModel({
    this.status,
    this.message,
  });

  factory LogoutModel.fromJson(Map<String, dynamic> json) {
    return LogoutModel(
      status: json['status'] as bool?,
      message: json['message']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'status': status,
        'message': message,
      };
}
