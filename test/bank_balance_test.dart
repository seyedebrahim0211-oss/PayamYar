import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:payamyar/bank_badge.dart';
import 'package:payamyar/bank_catalog.dart';
import 'package:payamyar/finance_logic.dart';
import 'package:payamyar/message_logic.dart';
import 'package:payamyar/report_logic.dart';

// 2026-12-19 is 1405/09/28.
MessageRecord sms(String sender, String body, DateTime date, {int? id}) =>
    MessageRecord(sender: sender, body: body, date: date, id: id);

void main() {
  final day = DateTime(2026, 12, 19, 12);

  test('the sender catalog matches the logo catalog', () {
    final asset = Map<String, String>.from(jsonDecode(File('assets/banks/senders.json').readAsStringSync()) as Map);
    expect(BankCatalog.senders.keys.toSet(), asset.keys.toSet()..remove('post'));
    for (final key in BankCatalog.senders.keys) {
      expect(BankCatalog.key(key), key);
      expect(BankBadge.senderKey(key), key);
    }
  });

  test('real bank layouts without a currency are read as rials', () {
    final cases = <(String, String, String?, int?, int?)>[
      ('BankMelli', 'بانک ملی ایران\nبرداشت:500,000-\nحساب:12345\nمانده:1,234,000\n0928-10:20', '2345', 123400, -50000),
      ('Bank Mellat', 'حساب1234567890\nبرداشت 500,000\nمانده 1,234,567\n05/09/28-10:20', '7890', 123456, -50000),
      ('BankPasargad', '123.456.7891234.1\n+1,000,000\n09/28_10:20\nمانده: 12,345,678', '2341', 1234567, 100000),
      ('BankSepah', 'واریز به حساب 0101234567008\nمبلغ: 3,000,000 ریال\nمانده: 8,500,000 ریال', '7008', 850000, 300000),
      ('BankTejarat', 'خرید\nکارت:603799******1234\nمبلغ:250,000\nموجودی:9,000,000\n10:20 1405/09/28', '1234', 900000, -25000),
      ('BankMellat', 'حساب 5566\nمانده 200,000-', '5566', -20000, null),
      ('BankMellat', 'موجودی قبلی: 900,000 موجودی فعلی: 700,000', null, 70000, null),
      ('BankMellat', 'واریز از کارت 6037-9911-2222-9999 به حساب 12340055 مبلغ 2,000,000 ریال مانده 7,000,000 ریال', '0055', 700000, 200000),
      ('BankMellat', 'مانده حساب 12345678: 500,000 ریال', '5678', 50000, null),
    ];
    for (final (sender, body, account, balance, move) in cases) {
      final m = sms(sender, body, day);
      final found = FinanceLogic.latestBalances([m]).single;
      expect((found.lastFour, found.amountTomans), (account, balance), reason: body);
      expect(FinanceLogic.parse(m)?.signed, move, reason: body);
    }
  });

  test('the newest SMS wins whatever layout it uses, and dates never create accounts', () {
    final list = FinanceLogic.latestBalances([
      sms('BankMellat', 'حساب 1234567890 موجودی: 9,000,000 ریال', DateTime(2026, 6, 1)),
      for (var d = 1; d <= 9; d++)
        sms('BankMellat', 'حساب1234567890\nبرداشت 10,000\nمانده ${d}00,000\n05/09/0$d-10:20', DateTime(2026, 11, 21 + d, 10, 21)),
    ]);
    expect(list, hasLength(1));
    expect(list.single.amountTomans, 90000);
    expect(list.single.updatedAt, DateTime(2026, 11, 30, 10, 20));
  });

  test('a delayed SMS does not replace a newer balance', () {
    final list = FinanceLogic.latestBalances([
      sms('BankMellat', 'حساب 5566\nبرداشت 1,000\nمانده 200,000\n1405/09/28-11:30', DateTime(2026, 12, 19, 11, 30)),
      sms('BankMellat', 'حساب 5566\nبرداشت 1,000\nمانده 900,000\n1405/09/28-09:00', DateTime(2026, 12, 19, 11, 45)),
    ]);
    expect(list.single.amountTomans, 20000);
  });

  test('equal times are decided by the message id', () {
    final list = FinanceLogic.latestBalances([
      sms('BankMellat', 'حساب 5566 مانده 200,000', day, id: 8),
      sms('BankMellat', 'حساب 5566 مانده 300,000', day, id: 7),
    ]);
    expect(list.single.amountTomans, 20000);
  });

  test('different sender spellings are one bank; the sender beats a bank named in the text', () {
    expect(FinanceLogic.bankOf('Bank Mellat', ''), 'بانک ملت');
    expect(FinanceLogic.bankOf('بانك ملت', ''), 'بانک ملت');
    expect(FinanceLogic.bankOf('BankMellat', 'انتقال به بانک ملی'), 'بانک ملت');
    expect(FinanceLogic.bankOf('+982100', 'انتقال به بانک دیگر'), '+982100');
  });

  test('later transactions without a balance update the account', () {
    final balance = FinanceLogic.latestBalances([
      sms('BankMellat', 'حساب 5566\nمانده 2,000,000', day),
      sms('BankMellat', 'حساب 5566\nبرداشت 300,000 ریال', day.add(const Duration(hours: 1))),
      sms('BankMellat', 'حساب 7788\nبرداشت 900,000 ریال', day.add(const Duration(hours: 2))),
    ]).single;
    expect(balance.amountTomans, 200000);
    expect(balance.laterCount, 1);
    expect(balance.currentTomans, 170000);
  });

  test('loans, SIM credit, people and one-time passwords are not bank money', () {
    final rows = [
      sms('BankMellat', 'مانده بدهی تسهیلات شما 5,000,000 ریال', day),
      sms('Irancell', 'موجودی شارژ حساب شما 12,000 ریال', day),
      sms('ایرانسل', 'موجودی حساب شما 12,000 ریال', day),
      sms('09121234567', 'بانک ملت حساب 5566 مانده 99,000,000 ریال', day),
      sms('BankMellat', 'رمز پویا: 123456\nخرید\nمبلغ 500,000 ریال', day),
      sms('BankMellat', 'خرید 500,000 ریال ناموفق', day),
    ];
    expect(FinanceLogic.latestBalances(rows), isEmpty);
    expect(FinanceLogic.extract(rows), isEmpty);
  });

  test('the total leaves out old and unclear accounts unless the user adds them', () {
    final report = buildReportAt([
      sms('BankMellat', 'حساب 5566\nمانده 2,000,000', day),
      sms('BankMelli', 'حساب 7788\nمانده 4,000,000', day.subtract(const Duration(days: 200))),
    ], day.add(const Duration(minutes: 1)));
    expect(report.balances, hasLength(2));
    expect(report.totalBalance, 200000);
    expect(report.totalFor({'+بانک ملی|7788'}), 600000);
    expect(report.totalFor({'-بانک ملت|5566'}), 0);
  });

  test('the same bank SMS delivered twice is one transaction', () {
    const body = 'حساب 5566\nبرداشت 300,000\nمانده 2,000,000';
    final report = buildReportAt([
      sms('BankMellat', body, day), sms('BankMellat', body, day.subtract(const Duration(seconds: 40))),
    ], day.add(const Duration(minutes: 1)));
    expect(report.withdrawals, 30000);
  });
}
