import 'package:professor_shared_models/professor_shared_models.dart';
import 'package:test/test.dart';

void main() {
  test('parses PostgREST customer payload with numeric and string amounts', () {
    final party = Party.fromJson({
      'id': '11111111-1111-4111-8111-111111111111',
      'tenant_id': 't-1',
      'code': 'CUS-00001',
      'name': 'Sync Customer',
      'phone': '733444555',
      'is_active': true,
      'opening_balance': 0,
      'updated_at': '2026-12-25T10:00:00+03:00',
    });
    expect(party.name, 'Sync Customer');
    expect(party.code, 'CUS-00001');
    expect(party.openingBalance, '0.0000');
    expect(party.updatedAt!.toUtc().hour, 7);
    final json = party.toJson();
    expect(json['phone'], '733444555');
    expect(Party.fromJson(json).name, 'Sync Customer');
  });

  test('parses invoice with string/number totals and numeric quantities', () {
    final invoice = SalesInvoice.fromJson({
      'id': 'i-1',
      'invoice_no': 'INV-00001',
      'status': 'paid',
      'subtotal': '200.0000',
      'discount_total': 10,
      'tax_total': 9.5,
      'total': 199.5,
      'paid_amount': '199.5000',
      'balance_due': 0,
      'invoice_date': '2026-12-25',
      'created_at': '2026-12-25T10:00:00Z',
    });
    expect(invoice.subtotal, '200.0000');
    expect(invoice.discountTotal, '10.0000');
    expect(invoice.taxTotal, '9.5000');
    expect(invoice.total, '199.5000');
    expect(invoice.balanceDue, '0.0000');
    expect(invoice.invoiceDate, DateTime(2026, 12, 25));
  });

  test('parses license, plan and dashboard with missing optional fields', () {
    final license = License.fromJson({
      'id': 'l-1',
      'license_key': 'LIC-ABC',
      'status': 'active',
      'plan_name': 'Professional',
      'max_users': 20,
      'max_branches': null,
      'expires_at': '2027-01-01T00:00:00Z',
    });
    expect(license.status, 'active');
    expect(license.maxUsers, 20);
    expect(license.maxBranches, isNull);
    expect(license.licenseKey, 'LIC-ABC');

    final plan = SubscriptionPlan.fromJson({
      'id': 'p-1',
      'code': 'professional',
      'name': 'Professional',
      'price': '49.0000',
      'features': {'pos': true},
      'max_users': 20,
    });
    expect(plan.price, '49.0000');
    expect(plan.features['pos'], true);
    expect(plan.isActive, isTrue);

    final stats = DashboardStats.fromJson({
      'total_sales': 1500.5,
      'receivables': '290.0000',
      'invoice_count': 3,
      'sales_by_day': [
        {'date': '2026-12-25', 'total': 100}
      ],
    });
    expect(stats.totalSales, '1500.5000');
    expect(stats.receivables, '290.0000');
    expect(stats.invoiceCount, 3);
    expect(stats.bankBalance, '0.0000');

    final tenant = Tenant.fromJson({'id': 't-1', 'name': 'Sync Store', 'slug': 'sync-store'});
    expect(tenant.baseCurrency, 'YER');
    expect(tenant.status, 'active');
    expect(tenant.settings, isEmpty);
  });
}
