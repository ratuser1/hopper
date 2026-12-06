/// Русское склонение: plural(5, 'приложение', 'приложения', 'приложений').
String plural(int n, String one, String few, String many) {
  final m10 = n % 10, m100 = n % 100;
  if (m10 == 1 && m100 != 11) return one;
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return few;
  return many;
}

String appsCount(int n) =>
    '$n ${plural(n, 'приложение', 'приложения', 'приложений')}';
