import 'dart:io';
import 'package:github/github.dart';
import 'package:intl4x/datetime_format.dart';

// ---------------------------------------------------------------------------
// CONFIGURATION
// ---------------------------------------------------------------------------

// Years to generate report for
const Map<int, List<int>> yearsToReport = {
  2025: [4],
};
const String outputFileName = 'GITHUB_QUARTERLY_REPORT.md';
// ---------------------------------------------------------------------------

void main(List<String> arguments) async {
  final githubToken = File('token').readAsStringSync();

  final auth = Authentication.withToken(githubToken);
  final client = GitHub(auth: auth);
  final targetUsername = arguments.first;

  try {
    // 1. Identify User
    final user = targetUsername.isNotEmpty
        ? await client.users.getUser(targetUsername)
        : await client.users.getCurrentUser();

    final login = user.login!;
    print('📊 Generating report for user: $login...');

    final buffer = StringBuffer();
    buffer.writeln('# GitHub Activity Report: @$login');
    buffer.writeln();
    buffer.writeln('''
Generated on: ${DateTimeFormat.yearMonthDayTime().format(DateTime.now())}''');
    buffer.writeln();

    // 2. Iterate through years and quarters
    for (final year in yearsToReport.keys) {
      buffer.writeln('## $year');
      buffer.writeln(
        '''
| Quarter | Timeframe | PRs Created | PRs Merged | PRs Reviewed | Issues Created | Issues Closed |''',
      );
      buffer.writeln('|---|---|---|---|---|---|---|');

      for (final q in yearsToReport[year]!) {
        // Skip future quarters
        final now = DateTime.now();
        final quarterStart = getQuarterStart(year, q);
        if (quarterStart.isAfter(now)) continue;

        final quarterEnd = getQuarterEnd(year, q);
        final dateQuery = '${quarterStart.format}..${quarterEnd.format}';

        stdout.write('   Processing Q$q $year... ');

        // 3. Fetch Metrics via Search API (Optimized for count)
        // We use JSON raw request because we only want "total_count",
        // fetching the actual objects is slow and unnecessary.

        // A. PRs Created
        final prsCreated = await getSearchCount(
          client,
          'author:$login type:pr created:$dateQuery',
        );

        // B. PRs Merged (Created by user and merged)
        final prsMerged = await getSearchCount(
          client,
          'author:$login type:pr is:merged created:$dateQuery',
        );

        // C. PRs Reviewed (Reviewed by user)
        // Note: 'reviewed-by' finds PRs where the user reviewed.
        final prsReviewed = await getSearchCount(
          client,
          'reviewed-by:$login type:pr created:$dateQuery',
        );

        // D. Issues Created
        final issuesCreated = await getSearchCount(
          client,
          'author:$login type:issue created:$dateQuery',
        );

        // E. Issues Closed (Created by user and closed)
        // Note: Finding issues closed BY the user (regardless of author) is not
        // supported purely by search.
        // This query finds issues authored by the user that were closed in this
        // period.
        final issuesClosed = await getSearchCount(
          client,
          'author:$login type:issue is:closed closed:$dateQuery',
        );

        // Append to Markdown table
        buffer.writeln(
          '| Q$q | ${quarterStart.format} - ${quarterEnd.format} '
          '| **$prsCreated** '
          '| $prsMerged '
          '| $prsReviewed '
          '| **$issuesCreated** '
          '| $issuesClosed |',
        );

        print('Done.');

        // GitHub Search API rate limit protection (30 req/min for search)
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      buffer.writeln();
    }

    // 4. Write File
    final file = File(outputFileName);
    await file.writeAsString(buffer.toString());

    print('\n✅ Report generated successfully: ${file.absolute.path}');
  } finally {
    client.dispose();
  }
}

// ---------------------------------------------------------------------------
// HELPERS
// ---------------------------------------------------------------------------

/// Executes a raw search query and returns the total_count.
Future<int> getSearchCount(GitHub client, String query) async {
  // We use the raw JSON API here because the Dart package's
  // search service abstracts away 'total_count' in favor of a Stream.
  final response = await client.getJSON<dynamic, Map<String, dynamic>>(
    '/search/issues',
    params: {
      'q': query,
      'per_page': '1',
    }, // per_page 1 because we only care about count
  );
  return response['total_count'] as int;
}

DateTime getQuarterStart(int year, int quarter) {
  return DateTime(year, (quarter - 1) * 3 + 1, 1);
}

DateTime getQuarterEnd(int year, int quarter) {
  // The 0th day of the next month is the last day of the current month
  final nextQuarterMonth = (quarter * 3) + 1;
  if (nextQuarterMonth > 12) {
    return DateTime(year + 1, 1, 0);
  }
  return DateTime(year, nextQuarterMonth, 0);
}

extension on DateTime {
  String get format => DateTimeFormat.yearMonthDay().format(this);
}
