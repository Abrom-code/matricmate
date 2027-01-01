import 'package:flutter/material.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/helpers/helper_functions.dart';
import 'package:matricmate/utils/helpers/rich_text_parser.dart';

/// Renders a parsed BBCode table as a Flutter [Table] widget.
class BBTableWidget extends StatelessWidget {
  const BBTableWidget({
    super.key,
    required this.rows,
    this.baseStyle,
    this.minWidth,
    this.cellBuilder,
  });

  /// Parsed rows — `rows[0]` is the header row.
  final List<List<String>> rows;

  /// Optional override for the body text style. When null the widget derives
  final TextStyle? baseStyle;

  /// Optional minimum width for the table. When null, defaults to screen width minus padding.
  final double? minWidth;

  /// Optional builder for rich cell content (e.g., interactive links in notifications).
  final Widget Function(String content, TextStyle style)? cellBuilder;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();

    final dark = AppHelperFunctions.isDark(context);

    // Derive column count from the widest row so ragged tables don't crash.
    final colCount = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    if (colCount == 0) return const SizedBox.shrink();

    final effectiveBaseStyle =
        baseStyle ??
        TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          height: 1.5,
          color: dark
              ? AppColors.white.withValues(alpha: 0.85)
              : AppColors.darkerGrey,
        );

    final headerStyle = effectiveBaseStyle.copyWith(
      fontWeight: FontWeight.w700,
      color: AppColors.primary,
    );

    final headerBg = dark
        ? AppColors.primary.withValues(alpha: 0.18)
        : Colors.teal.shade50;

    // Dark mode needs a visibly lighter border so the table doesn't vanish
    final borderSide = BorderSide(
      color: dark ? Colors.white.withValues(alpha: 0.12) : Colors.grey.shade300,
      width: 0.8,
    );
    final tableBorder = TableBorder(
      top: borderSide,
      bottom: borderSide,
      left: borderSide,
      right: borderSide,
      horizontalInside: borderSide,
      verticalInside: borderSide,
    );

    // Build TableRow list
    final tableRows = <TableRow>[];
    for (int i = 0; i < rows.length; i++) {
      final isHeader = i == 0;
      final row = rows[i];

      final cells = List.generate(colCount, (col) {
        final content = col < row.length ? row[col] : '';
        final style = isHeader ? headerStyle : effectiveBaseStyle;

        // Determine cell background
        Color cellBg;
        if (isHeader) {
          cellBg = headerBg;
        } else if (dark) {
          // Alternating rows: subtle elevation so the table is visible
          cellBg = i.isEven
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.white.withValues(alpha: 0.03);
        } else {
          cellBg = i.isEven ? Colors.grey.shade50 : Colors.transparent;
        }

        return TableCell(
          child: Container(
            color: cellBg,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            // Constrains each cell to a max width so long text wraps,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: cellBuilder != null
                  ? cellBuilder!(content, style)
                  : Text.rich(RichTextParser.parse(content, style)),
            ),
          ),
        );
      });

      tableRows.add(TableRow(children: cells));
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final effectiveMinWidth = minWidth ?? (screenWidth - 48);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: effectiveMinWidth),
        child: Table(
          border: tableBorder,
          // IntrinsicColumnWidth sizes each column to its content,
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: tableRows,
        ),
      ),
    );
  }
}
