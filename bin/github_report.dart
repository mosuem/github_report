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
    buffer.writeln('''
Generated on: ${DateTimeFormat.yearMonthDayTime().format(DateTime.now())}''');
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
          'author:$login type:pr created:$dateQuery is:public',
        );
        writeSection(buffer, '🚀 PRs Created', prsCreated);

        // --- B. PRs Reviewed ---
        final prsReviewed = await fetchItems(
          client,
          'reviewed-by:$login type:pr created:$dateQuery -author:$login is:public',
        );
        writeSection(buffer, '👀 PRs Reviewed', prsReviewed);

        // --- C. Issues Created ---
        final issuesCreated = await fetchItems(
          client,
          'author:$login type:issue created:$dateQuery is:public',
        );
        writeSection(buffer, '🐛 Issues Created', issuesCreated);

        // --- D. Issues Closed (Assigned OR Manually Closed) ---
        // 1. Fetch ALL closed issues where user was involved
        //    (Assigned, Commented, Mentioned, Author)
        stdout.write('\n      - Fetching potential closes (involved)... ');
        final potentialCloses = await fetchItems(
          client,
          'type:issue state:closed closed:$dateQuery involves:$login is:public',
        );

        // 2. Filter: Keep if Assignee OR Manually Closed by User
        //    This requires fetching details for non-assigned issues.
        final verifiedClosed = <Issue>[];
        stdout.write('Verifying closers');

        for (final issue in potentialCloses) {
          // Rule 1: If assigned to me, count it immediately.
          final isAssigned =
              issue.assignees?.any((a) => a.login == login) ?? false;
          if (isAssigned) {
            verifiedClosed.add(issue);
            continue;
          }

          // Rule 2: If not assigned, did I click the close button?
          // We MUST fetch the full issue detail to get the 'closed_by' field.
          try {
            final slug = RepositorySlug.full(
              issue.repositoryUrl!.split('/repos/').last,
            );
            final fullIssue = await client.issues.get(slug, issue.number);

            if (fullIssue.closedBy?.login == login) {
              verifiedClosed.add(fullIssue);
            }
            stdout.write('.'); // Progress dot
          } catch (e) {
            print(e);
          }
        }
        stdout.write(' Done.\n');

        writeSection(
          buffer,
          '🏁 Issues Closed (Assigned or Closed By Me)',
          verifiedClosed,
        );

        // --- E. Issues Triaged (Proxy) ---
        // Exclude issues we already counted as "Closed" to keep stats clean
        final issuesTriaged = await fetchItems(
          client,
          'type:issue commenter:$login -author:$login updated:$dateQuery is:public',
        );

        final closedIds = verifiedClosed.map((i) => i.id).toSet();
        final uniqueTriage = issuesTriaged
            .where((t) => !closedIds.contains(t.id))
            .toList();

        writeSection(
          buffer,
          '🗣️ Issues Triaged (Commented/Involved)',
          uniqueTriage,
        );

        // --- F. Summary Stats ---
        buffer.writeln('#### 📈 Quarter Summary');
        buffer.writeln('| Metric | Count |');
        buffer.writeln('|---|---|');
        buffer.writeln('| PRs Created | ${prsCreated.length} |');
        buffer.writeln('| PRs Reviewed | ${prsReviewed.length} |');
        buffer.writeln('| Issues Created | ${issuesCreated.length} |');
        buffer.writeln('| Issues Closed | ${verifiedClosed.length} |');
        buffer.writeln('| Issues Triaged | ${uniqueTriage.length} |');
        buffer.writeln();
        buffer.writeln('---');

        print('   Done with Quarter.');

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

Future<List<Issue>> fetchItems(GitHub client, String query) async {
  try {
    return await client.search.issues(query, pages: 5).toList();
  } catch (e, s) {
    print('Warning: Failed to fetch query "$query": $e');
    print(s);
    return [];
  }
}

void writeSection(StringBuffer buffer, String title, List<Issue> items) {
  if (items.isEmpty) return;

  final grouped = groupBy(items, (Issue i) => i.repositoryUrl);

  buffer.writeln('<details>');
  buffer.writeln(
    '<summary><strong>$title (${items.length})</strong></summary>',
  );
  buffer.writeln();

  for (final repoUrl in grouped.keys) {
    final repoName = repoUrl?.split('/repos/').last ?? 'Unknown Repo';
    final repoItems = grouped[repoUrl]!;

    buffer.writeln('  * **$repoName**');
    for (final item in repoItems) {
      final icon = item.state == 'closed' || item.state == 'merged'
          ? '🟣'
          : '🟢';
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
