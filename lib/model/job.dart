/// Lifecycle states of a scrape job.
enum JobStatus {
  queued,
  running,
  done,
  failed,
  cancelled;

  static JobStatus parse(String value) => JobStatus.values.firstWhere(
    (status) => status.name == value,
    orElse: () => JobStatus.queued,
  );

  bool get terminal =>
      this == JobStatus.done ||
      this == JobStatus.failed ||
      this == JobStatus.cancelled;
}

/// Per-item state inside a job.
enum JobItemStatus {
  pending,
  ok,
  empty,
  failed;

  static JobItemStatus parse(String value) => JobItemStatus.values.firstWhere(
    (status) => status.name == value,
    orElse: () => JobItemStatus.pending,
  );
}
