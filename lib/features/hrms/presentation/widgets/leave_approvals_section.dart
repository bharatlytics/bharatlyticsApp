import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../providers/attendance_provider.dart';

/// Enterprise Manager / HR "Leave Approvals" card for the Team tab.
///
/// Features:
/// - Fast 1-tap single approvals & rejections
/// - One-tap "Approve All Pending" batch action
/// - Clean leave-type chips and duration badges
/// - Real-time optimistic feedback with 409 conflict handling
class LeaveApprovalsSection extends StatefulWidget {
  const LeaveApprovalsSection({super.key});

  @override
  State<LeaveApprovalsSection> createState() => _LeaveApprovalsSectionState();
}

class _LeaveApprovalsSectionState extends State<LeaveApprovalsSection> {
  bool _expanded = true;
  final Set<String> _busy = {};
  bool _isBatchProcessing = false;

  Future<void> _act(Map<String, dynamic> req, String action) async {
    final id = (req['_id'] ?? req['id'] ?? '').toString();
    if (id.isEmpty || _busy.contains(id)) return;

    String? remarks;
    if (action == 'REJECT' || action == 'REJECT_CANCELLATION') {
      remarks = await _askRemarks(action == 'REJECT' ? 'Reject Leave Request' : 'Reject Cancellation');
      if (remarks == null || !mounted) return;
    }
    if (!mounted) return;

    setState(() => _busy.add(id));
    final result = await context.read<AttendanceProvider>().actionLeave(id, action, remarks);
    if (!mounted) return;
    setState(() => _busy.remove(id));

    final ok = result['success'] == true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text((ok ? result['message'] : result['error'])?.toString() ?? (ok ? 'Updated' : 'Failed')),
        backgroundColor: ok ? const Color(0xFF10B981) : const Color(0xFFEF4444),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  Future<void> _approveAll(List<Map<String, dynamic>> items) async {
    if (_isBatchProcessing || items.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Approve All Requests', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text('Are you sure you want to approve all ${items.length} pending leave request(s)?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
            child: const Text('Approve All'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => _isBatchProcessing = true);
    int successCount = 0;
    final att = context.read<AttendanceProvider>();

    for (final r in items) {
      final id = (r['_id'] ?? r['id'] ?? '').toString();
      final isCancel = r['status'] == 'CANCEL_REQUESTED';
      if (id.isNotEmpty) {
        final res = await att.actionLeave(id, isCancel ? 'APPROVE_CANCELLATION' : 'APPROVE');
        if (res['success'] == true) successCount++;
      }
    }

    if (!mounted) return;
    setState(() => _isBatchProcessing = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Approved $successCount leave request(s)'),
        backgroundColor: const Color(0xFF10B981),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<String?> _askRemarks(String title) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(hintText: 'Enter reason / remarks (optional)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            child: const Text('Confirm Reject'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  Color _leaveTypeColor(String type) {
    switch (type.toUpperCase()) {
      case 'CL':
        return const Color(0xFF3B82F6);
      case 'SL':
        return const Color(0xFFF59E0B);
      case 'EL':
        return const Color(0xFF10B981);
      case 'CO':
        return const Color(0xFF8B5CF6);
      default:
        return const Color(0xFF64748B);
    }
  }

  @override
  Widget build(BuildContext context) {
    final att = context.watch<AttendanceProvider>();
    final pending = att.pendingLeaveApprovals;
    if (pending.isEmpty && !att.isLoadingLeaveRequests) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(Icons.fact_check_rounded, size: 17, color: Color(0xFF4F46E5)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Row(
                      children: [
                        const Text(
                          'LEAVE APPROVALS',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF334155),
                            letterSpacing: 0.4,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF4F46E5),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${pending.length}',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (pending.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        backgroundColor: const Color(0xFFECFDF5),
                        foregroundColor: const Color(0xFF059669),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: _isBatchProcessing ? null : () => _approveAll(pending),
                      icon: _isBatchProcessing
                          ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.done_all_rounded, size: 14),
                      label: const Text('Approve All', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                  ),
                if (att.isLoadingLeaveRequests)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Icon(
                    _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    color: const Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
          ),
          if (_expanded && pending.isNotEmpty) ...[
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                itemCount: pending.length,
                separatorBuilder: (_, __) => const Divider(height: 14, color: Color(0xFFF8FAFC)),
                itemBuilder: (_, i) => _buildRow(pending[i]),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRow(Map<String, dynamic> r) {
    final id = (r['_id'] ?? r['id'] ?? '').toString();
    final isCancel = r['status'] == 'CANCEL_REQUESTED';
    final busy = _busy.contains(id);
    final days = r['totalDays'];
    final leaveType = (r['leaveType'] ?? 'CL').toString();
    final dateLabel = r['startDate'] == r['endDate'] ? '${r['startDate']}' : '${r['startDate']} → ${r['endDate']}';
    final name = (r['employeeName'] ?? r['employeeId'] ?? 'Employee').toString();
    final initials = name.isNotEmpty ? name.substring(0, name.length >= 2 ? 2 : 1).toUpperCase() : 'EM';
    final typeColor = _leaveTypeColor(leaveType);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Employee initials avatar
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: typeColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(
            child: Text(
              initials,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: typeColor),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      name,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: typeColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      leaveType,
                      style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: typeColor),
                    ),
                  ),
                  if (isCancel) ...[
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'CANCEL',
                        style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, color: Color(0xFFDC2626)),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '$dateLabel · ${days ?? 1} day(s)',
                style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
              ),
              if ((r['reason'] ?? '').toString().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '${r['reason']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (busy)
          const Padding(
            padding: EdgeInsets.all(8),
            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: isCancel ? 'Approve Cancellation' : 'Approve Leave',
                visualDensity: VisualDensity.compact,
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFECFDF5),
                  padding: const EdgeInsets.all(6),
                ),
                icon: const Icon(Icons.check_rounded, color: Color(0xFF059669), size: 18),
                onPressed: () => _act(r, isCancel ? 'APPROVE_CANCELLATION' : 'APPROVE'),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: isCancel ? 'Reject Cancellation' : 'Reject Leave',
                visualDensity: VisualDensity.compact,
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFFEF2F2),
                  padding: const EdgeInsets.all(6),
                ),
                icon: const Icon(Icons.close_rounded, color: Color(0xFFDC2626), size: 18),
                onPressed: () => _act(r, isCancel ? 'REJECT_CANCELLATION' : 'REJECT'),
              ),
            ],
          ),
      ],
    );
  }
}
