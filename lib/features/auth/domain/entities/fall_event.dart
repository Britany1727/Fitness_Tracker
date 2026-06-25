enum FallStatus {
  detected,
  confirmationRequired,
  resolved,
}

class FallEvent {
  final FallStatus status;

  const FallEvent({required this.status});
}
