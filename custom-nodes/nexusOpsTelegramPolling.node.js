'use strict';

/**
 * Private NEXUS OPS adapter for Telegram Bot API read-only polling.
 *
 * The access token is obtained from n8n's encrypted telegramApi credential at
 * execution time. It is never a node parameter, workflow expression, output
 * field, or log message.
 */
class nexusOpsTelegramPolling {
  description = {
    displayName: 'NEXUS OPS Telegram Polling',
    name: 'nexusOpsTelegramPolling',
    group: ['transform'],
    version: 1,
    description: 'Read-only Telegram Bot API polling using the encrypted Telegram credential',
    defaults: { name: 'NEXUS OPS Telegram Polling' },
    inputs: ['main'],
    outputs: ['main'],
    credentials: [{ name: 'telegramApi', required: true }],
    properties: [
      {
        displayName: 'Operation',
        name: 'operation',
        type: 'options',
        options: [
          { name: 'Get Bot Identity', value: 'getMe' },
          { name: 'Get Webhook Information', value: 'getWebhookInfo' },
          { name: 'Get Updates', value: 'getUpdates' },
        ],
        default: 'getUpdates',
      },
      {
        displayName: 'Offset',
        name: 'offset',
        type: 'number',
        default: 0,
        typeOptions: { minValue: 0 },
        displayOptions: { show: { operation: ['getUpdates'] } },
      },
      {
        displayName: 'Limit',
        name: 'limit',
        type: 'number',
        default: 100,
        typeOptions: { minValue: 1, maxValue: 100 },
        displayOptions: { show: { operation: ['getUpdates'] } },
      },
      {
        displayName: 'Long Poll Timeout (seconds)',
        name: 'pollTimeout',
        type: 'number',
        default: 10,
        typeOptions: { minValue: 0, maxValue: 50 },
        displayOptions: { show: { operation: ['getUpdates'] } },
      },
      {
        displayName: 'Allowed Updates JSON',
        name: 'allowedUpdates',
        type: 'string',
        default: '["callback_query"]',
        description: 'Telegram update types to retrieve. Keep this allowlisted and minimal.',
        displayOptions: { show: { operation: ['getUpdates'] } },
      },
    ],
  };

  async execute() {
    const operation = this.getNodeParameter('operation', 0);
    const credentials = await this.getCredentials('telegramApi');
    const baseUrl = String(credentials.baseUrl || 'https://api.telegram.org').replace(/\/+$/, '');
    const token = String(credentials.accessToken || '');

    let parsedBaseUrl;
    try {
      parsedBaseUrl = new URL(baseUrl);
    } catch {
      throw new Error('Telegram credential base URL is invalid');
    }
    if (parsedBaseUrl.origin !== 'https://api.telegram.org' || parsedBaseUrl.pathname !== '/' ||
      parsedBaseUrl.username || parsedBaseUrl.password || parsedBaseUrl.search || parsedBaseUrl.hash) {
      throw new Error('Telegram credential base URL must be https://api.telegram.org');
    }
    if (!/^\d{1,16}:[A-Za-z0-9_-]{3,128}$/.test(token)) {
      throw new Error('Telegram access token has an invalid format');
    }

    const endpoint = operation === 'getMe'
      ? 'getMe'
      : operation === 'getWebhookInfo'
        ? 'getWebhookInfo'
        : operation === 'getUpdates'
          ? 'getUpdates'
          : null;
    if (!endpoint) throw new Error('Unsupported Telegram polling operation');

    const query = {};
    if (endpoint === 'getUpdates') {
      const offset = Number(this.getNodeParameter('offset', 0));
      const limit = Number(this.getNodeParameter('limit', 0));
      const pollTimeout = Number(this.getNodeParameter('pollTimeout', 0));
      let allowedUpdates;
      try {
        allowedUpdates = JSON.parse(String(this.getNodeParameter('allowedUpdates', 0)));
      } catch {
        throw new Error('Allowed Updates JSON is invalid');
      }
      if (!Number.isInteger(offset) || offset < 0 || !Number.isInteger(limit) || limit < 1 || limit > 100 ||
        !Number.isInteger(pollTimeout) || pollTimeout < 0 || pollTimeout > 50 || !Array.isArray(allowedUpdates)) {
        throw new Error('Telegram polling parameters are invalid');
      }
      query.offset = offset;
      query.limit = limit;
      query.timeout = pollTimeout;
      query.allowed_updates = JSON.stringify(allowedUpdates);
    }

    const requestUrl = `https://api.telegram.org/bot${token}/${endpoint}`;
    const requestTimeout = endpoint === 'getUpdates'
      ? Math.min(65000, Math.max(5000, (Number(query.timeout) + 5) * 1000))
      : 15000;

    let response;
    try {
      response = await this.helpers.request({
        method: 'GET',
        uri: requestUrl,
        qs: query,
        json: true,
        timeout: requestTimeout,
        followRedirect: false,
        followAllRedirects: false,
      });
    } catch {
      // Never rethrow the provider error: request objects can contain the bot URL.
      return [[{ json: { ok: false, error_code: 599, error_type: 'transport_failure' } }]];
    }

    // Copy only Telegram response fields; never return request metadata or URLs.
    const safeResponse = { ok: response?.ok === true };
    if (Number.isInteger(response?.error_code)) safeResponse.error_code = response.error_code;
    if (response?.result !== undefined) safeResponse.result = response.result;
    return [[{ json: safeResponse }]];
  }
}

module.exports = { nexusOpsTelegramPolling };
