abstract class Failure {
  final String message;
  final int? statusCode;
  final dynamic details;

  const Failure({required this.message, this.statusCode, this.details});

  @override
  String toString() => message;
}

class ServerFailure extends Failure {
  const ServerFailure({required super.message, super.statusCode, super.details});
}

class NetworkFailure extends Failure {
  const NetworkFailure({super.message = 'No active network connection. Please check your internet or Wi-Fi.'});
}

class AuthFailure extends Failure {
  final int? remainingAttempts;
  final int? lockoutSeconds;

  const AuthFailure({
    required super.message,
    this.remainingAttempts,
    this.lockoutSeconds,
  });
}

class SecurityFailure extends Failure {
  const SecurityFailure({super.message = 'Security protocol verification failed. Request blocked by policy.'});
}
