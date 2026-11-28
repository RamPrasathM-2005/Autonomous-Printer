Future<T> withRefreshLock<T>(String group, Future<T> Function() action) =>
    action();
