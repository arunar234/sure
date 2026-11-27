/// A /api/v1/amazon response with one missing refund, one return not shipped
/// back and one confirmed refund across two Amazon accounts.
Map<String, dynamic> amazonFixture() => {
      'accounts': [
        {'id': '1', 'name': 'Arun', 'last_synced_at': '2026-11-20T10:00:00Z'},
        {'id': '2', 'name': 'Lavanya', 'last_synced_at': '2026-11-21T10:00:00Z'},
      ],
      'include_store_card': true,
      'currency': 'USD',
      'money_at_risk': 41.43,
      'not_shipped_total': 55.19,
      'buckets': [
        for (final b in [
          ['not_shipped', 1, 'Not shipped', false],
          ['return_pending', 0, 'Return pending', false],
          ['missing', 1, 'Missing credit', true],
          ['review', 0, 'Review', true],
          ['unlinked', 0, 'Card not linked', false],
          ['off_card', 0, 'Gift card', false],
          ['pending', 0, 'Pending', false],
          ['confirmed', 1, 'Confirmed', false],
        ])
          {
            'key': b[0],
            'count': b[1],
            'label': b[2],
            'title': '${b[2]} title',
            'description': '${b[2]} description',
            'at_risk': b[3],
          },
      ],
      'rows': [
        {
          'bucket': 'missing',
          'amazon_account': 'Arun',
          'title': 'USB-C Cable 3-pack',
          'amount': 41.43,
          'note': 'No matching card credit found.',
          'refunded_on': '2026-10-01',
          'payment_method': 'Visa ****1234',
          'ordered_on': '2026-09-20',
          'order_total': 41.43,
        },
        {
          'bucket': 'not_shipped',
          'amazon_account': 'Lavanya',
          'title': 'Speaker Stands',
          'amount': 55.19,
          'note': r'$55.19 at risk until you ship it back',
          'status_detail': 'Return window closes Dec 1',
          'ordered_on': '2026-11-10',
          'order_total': 55.19,
        },
        {
          'bucket': 'confirmed',
          'amazon_account': 'Arun',
          'title': 'Desk Lamp',
          'amount': 24.99,
          'note': r'Card credited $24.99 on Oct 4 (Visa)',
          'refunded_on': '2026-10-01',
          'payment_method': 'Visa ****1234',
        },
      ],
      'recent_captures': [
        {'account': 'Arun', 'kind': 'payments', 'found': 20, 'new': 3, 'error': null, 'created_at': '2026-11-20T10:00:00Z'},
      ],
    };
