import 'dart:io';

import 'package:collection/collection.dart'; // Add this to pubspec.yaml
import 'package:github/github.dart';
import 'package:intl4x/datetime_format.dart'; // Add this to pubspec.yaml

// ---------------------------------------------------------------------------
// CONFIGURATION
// ---------------------------------------------------------------------------

// Years to generate report for
const Map<int, List<int>> yearsToReport = {
  2025: [4],
};
const String outputFileName = 'GITHUB_DETAILED_REPORT.md';

// ---------------------------------------------------------------------------

void main(List<String> arguments) async {
  // Ensure you have a file named 'token' with your GH PAT
  final githubToken = File('token').readAsStringSync().trim();

  final auth = Authentication.withToken(githubToken);
  final client = GitHub(auth: auth);
  final targetUsername = arguments.isNotEmpty ? arguments.first : null;

  try {
    // 1. Identify User
    final user = targetUsername != null
        ? await client.users.getUser(targetUsername)
        : await client.users.getCurrentUser();

    final login = user.login!;
    print('📊 Generating detailed report for user: $login...');

    final buffer = StringBuffer();
    buffer.writeln('# GitHub Activity Report: @$login');
    buffer.writeln();
    buffer.writeln(
      'Generated on: ${DateTime.now().toIso8601String().split('T').first}',
    );
    buffer.writeln();

    // 2. Iterate through years and quarters
    for (final year in yearsToReport.keys) {
      buffer.writeln('## $year');

      for (final q in yearsToReport[year]!) {
        // Skip future quarters
        final now = DateTime.now();
        final quarterStart = getQuarterStart(year, q);
        if (quarterStart.isAfter(now)) continue;

        final quarterEnd = getQuarterEnd(year, q);
        final dateQuery = '${quarterStart.format}..${quarterEnd.format}';

        stdout.write('   Processing Q$q $year... ');
        buffer.writeln('### Q$q ($dateQuery)');

        // --- A. PRs Created ---
        final prsCreated = await fetchItems(
          client,
          'author:$login type:pr created:$dateQuery',
        );
        writeSection(buffer, '🚀 PRs Created', prsCreated);

        // --- B. PRs Reviewed ---
        final prsReviewed = await fetchItems(
          client,
          'reviewed-by:$login type:pr created:$dateQuery -author:$login',
        );
        writeSection(buffer, '👀 PRs Reviewed', prsReviewed);

        // --- C. Issues Created ---
        final issuesCreated = await fetchItems(
          client,
          'author:$login type:issue created:$dateQuery',
        );
        writeSection(buffer, '🐛 Issues Created', issuesCreated);

        // --- D. Summary Stats for the Quarter ---
        buffer.writeln('#### 📈 Quarter Summary');
        buffer.writeln('| Metric | Count |');
        buffer.writeln('|---|---|');
        buffer.writeln('| PRs Created | ${prsCreated.length} |');
        buffer.writeln('| PRs Reviewed | ${prsReviewed.length} |');
        buffer.writeln('| Issues Created | ${issuesCreated.length} |');
        buffer.writeln();
        buffer.writeln('---');

        print('Done.');

        // Rate limit protection
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }

    // 3. Write File
    final file = File(outputFileName);
    await file.writeAsString(buffer.toString());

    print('\n✅ Report generated successfully: ${file.absolute.path}');
  } catch (e, stack) {
    print('Error: $e');
    print(stack);
  } finally {
    client.dispose();
  }
}

// ---------------------------------------------------------------------------
// LOGIC & HELPERS
// ---------------------------------------------------------------------------

/// Fetches all items for a query and returns them as a list of Issue objects
/// (Note: In GitHub API, PRs are returned as "Issues" in search)
Future<List<Issue>> fetchItems(GitHub client, String query) async {
  try {
    // We stream the results to get the full list
    return await client.search.issues(query, pages: 5).toList();
    // pages: 5 caps it at 500 items per category to prevent infinite loops on
    // massive users
  } catch (e, s) {
    print('Warning: Failed to fetch query "$query": $e');
    print(s);
    return [];
  }
}

/// Formats a list of items into a collapsible Markdown section grouped by Repo
void writeSection(StringBuffer buffer, String title, List<Issue> items) {
  if (items.isEmpty) return;

  // Group items by Repository URL (simplest unique ID available in search results)
  final grouped = groupBy(items, (Issue i) => i.repositoryUrl);

  buffer.writeln('<details>');
  buffer.writeln(
    '<summary><strong>$title (${items.length})</strong></summary>',
  );
  buffer.writeln();

  for (final repoUrl in grouped.keys) {
    // Extract readable repo name from URL (e.g., https://api.github.com/repos/dart-lang/sdk -> dart-lang/sdk)
    final repoName = repoUrl?.split('/repos/').last ?? 'Unknown Repo';
    final repoItems = grouped[repoUrl]!;

    buffer.writeln('  * **$repoName**');
    for (final item in repoItems) {
      final icon = item.state == 'closed' || item.state == 'merged'
          ? '🟣'
          : '🟢';
      // Escape brackets in title to prevent markdown breaking
      final cleanTitle = item.title.replaceAll('[', '(').replaceAll(']', ')');
      buffer.writeln(
        '    * $icon [${item.number}](${item.htmlUrl}) - $cleanTitle',
      );
    }
  }

  buffer.writeln();
  buffer.writeln('</details>');
  buffer.writeln();
}

DateTime getQuarterStart(int year, int quarter) {
  return DateTime(year, (quarter - 1) * 3 + 1, 1);
}

DateTime getQuarterEnd(int year, int quarter) {
  final nextQuarterMonth = (quarter * 3) + 1;
  if (nextQuarterMonth > 12) {
    return DateTime(year + 1, 1, 0);
  }
  return DateTime(year, nextQuarterMonth, 0);
}

extension on DateTime {
  String get format => DateTimeFormat.yearMonthDay().format(this);
}
