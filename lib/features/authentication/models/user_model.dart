import 'package:matricmate/utils/helpers/app_clock.dart';

class UserModel {
  final String id;
  final String firstName;
  final String lastName;
  final String email;
  final String? password;
  final String stream;

  /// subscription status: inactive | pending | active
  final String status;

  /// Account creation timestamp used for notification filtering.
  final DateTime? createdAt;

  /// Number of receipt upload attempts
  final int receiptUploadCount;

  /// The plan key the user subscribed to (e.g. '1_year').
  final String? subscriptionPlan;

  /// When the current subscription expires.
  final DateTime? subscriptionExpiresAt;

  UserModel({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.email,
    required this.stream,
    this.password,
    this.status = 'inactive',
    this.createdAt,
    this.receiptUploadCount = 0,
    this.subscriptionPlan,
    this.subscriptionExpiresAt,
  });

  /// FROM JSON (Supabase → Dart)
  factory UserModel.fromJson(Map<String, dynamic> json) {
    var firstName = json['first_name']?.toString() ?? '';
    var lastName = json['last_name']?.toString() ?? '';
    final fullName = json['full_name']?.toString() ?? '';

    if (firstName.isEmpty && lastName.isEmpty && fullName.isNotEmpty) {
      final (f, l) = UserModel.parseFullName(fullName);
      firstName = f;
      lastName = l;
    }

    return UserModel(
      id: json['id']?.toString() ?? '',
      firstName: firstName,
      lastName: lastName,
      email: json['email']?.toString() ?? '',
      stream: json['stream']?.toString() ?? '',
      status: json['subscription_status']?.toString() ?? 'inactive',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())
          : null,
      receiptUploadCount: (json['receipt_upload_count'] as num?)?.toInt() ?? 0,
      subscriptionPlan: json['subscription_plan']?.toString(),
      subscriptionExpiresAt: json['subscription_expires_at'] != null
          ? DateTime.tryParse(json['subscription_expires_at'].toString())
          : null,
    );
  }

  // from local db
  factory UserModel.fromMap(Map<String, dynamic> json) =>
      UserModel.fromJson(json);

  /// Constructs a [UserModel] from Supabase Auth identity metadata.
  factory UserModel.fromAuthMetadata({
    required String id,
    String? email,
    Map<String, dynamic>? metadata,
    String status = 'inactive',
  }) {
    final meta = metadata ?? const <String, dynamic>{};
    final fullNameMeta = (meta['full_name'] as String?)?.trim() ?? '';
    var fName = meta['first_name']?.toString() ?? '';
    var lName = meta['last_name']?.toString() ?? '';
    if (fName.isEmpty && lName.isEmpty && fullNameMeta.isNotEmpty) {
      final parsed = UserModel.parseFullName(fullNameMeta);
      fName = parsed.$1;
      lName = parsed.$2;
    }
    final rawStream = meta['stream']?.toString().toLowerCase().trim() ?? '';
    final streamStr = rawStream.isNotEmpty ? rawStream : 'natural';

    return UserModel(
      id: id,
      firstName: fName,
      lastName: lName,
      email: (email ?? meta['email']?.toString() ?? '').trim(),
      stream: streamStr,
      status: status,
    );
  }

  /// TO JSON (Dart → Supabase) for profile operations only.
  /// NOTE: receipt_upload_count, subscription_plan, and
  /// subscription_expires_at are intentionally excluded — they are managed
  /// by server-side logic and must never be overwritten by a profile
  /// save/upsert.
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'first_name': firstName,
      'last_name': lastName,
      'email': email,
      'stream': stream,
      'subscription_status': status,
    };
  }

  // to local db
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'first_name': firstName,
      'last_name': lastName,
      'email': email,
      'stream': stream,
      'subscription_status': status,
      'created_at': createdAt?.toIso8601String(),
      'receipt_upload_count': receiptUploadCount,
      'subscription_plan': subscriptionPlan,
      'subscription_expires_at': subscriptionExpiresAt?.toIso8601String(),
    };
  }

  /// COPY WITH
  UserModel copyWith({
    String? id,
    String? firstName,
    String? lastName,
    String? email,
    String? stream,
    String? password,
    String? status,
    DateTime? createdAt,
    int? receiptUploadCount,
    String? subscriptionPlan,
    DateTime? subscriptionExpiresAt,
  }) {
    return UserModel(
      id: id ?? this.id,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      email: email ?? this.email,
      stream: stream ?? this.stream,
      password: password ?? this.password,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      receiptUploadCount: receiptUploadCount ?? this.receiptUploadCount,
      subscriptionPlan: subscriptionPlan ?? this.subscriptionPlan,
      subscriptionExpiresAt:
          subscriptionExpiresAt ?? this.subscriptionExpiresAt,
    );
  }

  /// EMPTY USER
  static UserModel empty() => UserModel(
    id: '',
    firstName: '',
    lastName: '',
    email: '',
    stream: '',
    status: 'inactive',
    receiptUploadCount: 0,
  );

  /// FULL NAME
  String get fullName => '$firstName $lastName'.trim();

  static List<String> nameParts(String fullName) => fullName.split(' ');

  /// Splits a single full name string into (firstName, lastName)
  static (String, String) parseFullName(String fullName) {
    final parts = fullName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    final first = parts.isNotEmpty ? parts.first : '';
    final last = parts.length > 1 ? parts.sublist(1).join(' ') : '';
    return (first, last);
  }

  /// User is active if status is 'active' AND subscription has not expired.
  /// Legacy users without an expiry date are treated as active (lifetime).
  bool get isActive {
    if (status != 'active') return false;
    if (subscriptionExpiresAt == null) return true;
    return subscriptionExpiresAt!.isAfter(AppClock.utcNow());
  }

  bool get isPending => status == 'pending';
  bool get isInactive => status == 'inactive';

  /// True when status is 'active' but expiry date has passed.
  bool get isExpired =>
      status == 'active' &&
      subscriptionExpiresAt != null &&
      subscriptionExpiresAt!.isBefore(AppClock.utcNow());

  bool get exceededUploadLimit => receiptUploadCount >= 2;

  /// True when the user should see upgrade prompts (inactive OR expired).
  /// Use this for banners / settings tiles instead of checking `isInactive` alone.
  bool get needsUpgrade => !isActive && !isPending;

  /// Human-readable remaining time (e.g. "184 days left").
  String get remainingDaysText {
    if (subscriptionExpiresAt == null) return '';
    final diff = subscriptionExpiresAt!.difference(AppClock.utcNow()).inDays;
    if (diff <= 0) return 'Expired';
    if (diff > 365) return '${(diff / 365).toStringAsFixed(1)} years left';
    if (diff > 30) return '${(diff / 30).floor()} months left';
    return '$diff days left';
  }
}
