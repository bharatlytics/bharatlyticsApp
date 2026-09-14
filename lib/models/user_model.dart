class UserModel {
  final String id;
  final String email;
  final String name;
  final String role; // 'client_admin', 'facility_manager', 'employee', 'security_guard'
  final String? companyId;
  final String? companyName;
  final String? companyCode;
  final String? avatarUrl;
  final String? department;
  final String? designation;
  final List<String> permissions;

  UserModel({
    required this.id,
    required this.email,
    required this.name,
    required this.role,
    this.companyId,
    this.companyName,
    this.companyCode,
    this.avatarUrl,
    this.department,
    this.designation,
    this.permissions = const [],
  });

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['_id'] ?? json['id'] ?? '',
      email: json['email'] ?? '',
      name: json['name'] ?? json['fullName'] ?? json['email']?.split('@').first ?? 'User',
      role: json['role'] ?? (json['roles'] is List && (json['roles'] as List).isNotEmpty ? json['roles'][0] : 'employee'),
      companyId: json['companyId']?.toString(),
      companyName: json['companyName'] ?? json['company']?['companyName'],
      companyCode: json['companyCode'] ?? json['company']?['companyCode'],
      avatarUrl: json['avatarUrl'] ?? json['photoUrl'],
      department: json['department'],
      designation: json['designation'] ?? json['title'],
      permissions: json['permissions'] is List ? List<String>.from(json['permissions']) : [],
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'email': email,
    'name': name,
    'role': role,
    'companyId': companyId,
    'companyName': companyName,
    'companyCode': companyCode,
  };
}
