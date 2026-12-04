import { workflow, node, trigger, newCredential, expr } from '@n8n/workflow-sdk';

const manual = trigger({
  type: 'n8n-nodes-base.manualTrigger', version: 1,
  config: { name: 'Manual CRM Connectivity Verification', position: [-1200, 0], parameters: {} },
  output: [{}],
});

const seed = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Seed Synthetic CRM Test', position: [-980, 0],
    parameters: { mode: 'runOnceForAllItems', language: 'javaScript', jsCode: "const run_id = 'p5b2-' + Date.now().toString(36); return [{ json: { run_id, created_at: new Date().toISOString(), test_scope: 'accounts_contacts_leads_tasks' } }];" },
  },
  output: [{ run_id: 'p5b2-sample', created_at: '2026-11-29T00:00:00.000Z', test_scope: 'accounts_contacts_leads_tasks' }],
});

const currentUser = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: 'Get Current API User', position: [-760, 220],
    parameters: { method: 'GET', url: 'http://espocrm/api/v1/App/user', authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{ body: { id: 'api-user-sample' }, statusCode: 200 }],
});

const otherOwnerCreate = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: 'Create Other-Owner Probe Account', position: [-540, 220],
    parameters: { method: 'POST', url: 'http://espocrm/api/v1/Account', authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', sendBody: true, contentType: 'json', specifyBody: 'json', jsonBody: expr("{{ JSON.stringify({ name: \"NEXUS OPS P5B2 Other Owner \" + $(\"Seed Synthetic CRM Test\").first().json.run_id, description: \"Ownership boundary probe; assigned to EspoCRM system user\", assignedUserId: \"system\" }) }}"), options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{ body: { id: 'other-owner-account-sample' }, statusCode: 200 }],
});

const otherOwnerRead = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: 'Read Other-Owner Probe Account', position: [-320, 220],
    parameters: { method: 'GET', url: expr("{{ 'http://espocrm/api/v1/Account/' + ($(\"Create Other-Owner Probe Account\").first().json.body?.id ?? $(\"Create Other-Owner Probe Account\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{ statusCode: 403 }],
});

const accountCreate = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Create Synthetic Account", position: [-760, 0],
    parameters: { method: 'POST', url: expr("{{ 'http://espocrm/api/v1/Account' }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', sendBody: true, contentType: 'json', specifyBody: 'json', jsonBody: expr("{{ JSON.stringify({ name: \"NEXUS OPS P5B2 Account \" + $(\"Seed Synthetic CRM Test\").first().json.run_id, description: \"Manual Phase 5B.2 connectivity verification\", assignedUserId: $(\"Get Current API User\").first().json.body?.user?.id ?? $(\"Get Current API User\").first().json.id }) }}"), options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"account-sample"},"statusCode":200}],
});

const accountRead = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Read Own Account", position: [-540, 0],
    parameters: { method: 'GET', url: expr("{{ 'http://espocrm/api/v1' + \"/Account/\" + ($(\"Create Synthetic Account\").first().json.body?.id ?? $(\"Create Synthetic Account\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"account-sample"},"statusCode":200}],
});

const accountUpdate = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Update Own Account", position: [-320, 0],
    parameters: { method: 'PUT', url: expr("{{ 'http://espocrm/api/v1' + \"/Account/\" + ($(\"Create Synthetic Account\").first().json.body?.id ?? $(\"Create Synthetic Account\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', sendBody: true, contentType: 'json', specifyBody: 'json', jsonBody: expr("{{ JSON.stringify({ description: \"Updated by NEXUS OPS P5B2 verification\" }) }}"), options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"account-sample"},"statusCode":200}],
});

const accountDelete = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Attempt Account Delete", position: [-100, 0],
    parameters: { method: 'DELETE', url: expr("{{ 'http://espocrm/api/v1' + \"/Account/\" + ($(\"Create Synthetic Account\").first().json.body?.id ?? $(\"Create Synthetic Account\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"statusCode":403}],
});

const contactCreate = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Create Synthetic Contact", position: [120, 0],
    parameters: { method: 'POST', url: expr("{{ 'http://espocrm/api/v1/Contact' }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', sendBody: true, contentType: 'json', specifyBody: 'json', jsonBody: expr("{{ JSON.stringify({ firstName: \"NEXUS\", lastName: \"P5B2 Contact \" + $(\"Seed Synthetic CRM Test\").first().json.run_id, emailAddress: \"nexus-ops-p5b2+\" + $(\"Seed Synthetic CRM Test\").first().json.run_id + \"@example.invalid\", accountId: $(\"Create Synthetic Account\").first().json.body?.id ?? $(\"Create Synthetic Account\").first().json.id, assignedUserId: $(\"Get Current API User\").first().json.body?.user?.id ?? $(\"Get Current API User\").first().json.id }) }}"), options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"contact-sample"},"statusCode":200}],
});

const contactRead = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Read Own Contact", position: [340, 0],
    parameters: { method: 'GET', url: expr("{{ 'http://espocrm/api/v1' + \"/Contact/\" + ($(\"Create Synthetic Contact\").first().json.body?.id ?? $(\"Create Synthetic Contact\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"contact-sample"},"statusCode":200}],
});

const contactUpdate = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Update Own Contact", position: [560, 0],
    parameters: { method: 'PUT', url: expr("{{ 'http://espocrm/api/v1' + \"/Contact/\" + ($(\"Create Synthetic Contact\").first().json.body?.id ?? $(\"Create Synthetic Contact\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', sendBody: true, contentType: 'json', specifyBody: 'json', jsonBody: expr("{{ JSON.stringify({ description: \"Updated by NEXUS OPS P5B2 verification\" }) }}"), options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"contact-sample"},"statusCode":200}],
});

const contactDelete = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Attempt Contact Delete", position: [780, 0],
    parameters: { method: 'DELETE', url: expr("{{ 'http://espocrm/api/v1' + \"/Contact/\" + ($(\"Create Synthetic Contact\").first().json.body?.id ?? $(\"Create Synthetic Contact\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"statusCode":403}],
});

const leadCreate = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Create Synthetic Lead", position: [1000, 0],
    parameters: { method: 'POST', url: expr("{{ 'http://espocrm/api/v1/Lead' }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', sendBody: true, contentType: 'json', specifyBody: 'json', jsonBody: expr("{{ JSON.stringify({ name: \"NEXUS OPS P5B2 Lead \" + $(\"Seed Synthetic CRM Test\").first().json.run_id, firstName: \"Synthetic\", lastName: \"Lead \" + $(\"Seed Synthetic CRM Test\").first().json.run_id, emailAddress: \"nexus-ops-lead+\" + $(\"Seed Synthetic CRM Test\").first().json.run_id + \"@example.invalid\", accountName: \"NEXUS OPS P5B2\", assignedUserId: $(\"Get Current API User\").first().json.body?.user?.id ?? $(\"Get Current API User\").first().json.id }) }}"), options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"lead-sample"},"statusCode":200}],
});

const leadRead = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Read Own Lead", position: [1220, 0],
    parameters: { method: 'GET', url: expr("{{ 'http://espocrm/api/v1' + \"/Lead/\" + ($(\"Create Synthetic Lead\").first().json.body?.id ?? $(\"Create Synthetic Lead\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"lead-sample"},"statusCode":200}],
});

const leadUpdate = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Update Own Lead", position: [1440, 0],
    parameters: { method: 'PUT', url: expr("{{ 'http://espocrm/api/v1' + \"/Lead/\" + ($(\"Create Synthetic Lead\").first().json.body?.id ?? $(\"Create Synthetic Lead\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', sendBody: true, contentType: 'json', specifyBody: 'json', jsonBody: expr("{{ JSON.stringify({ description: \"Updated by NEXUS OPS P5B2 verification\" }) }}"), options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"lead-sample"},"statusCode":200}],
});

const leadDelete = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Attempt Lead Delete", position: [1660, 0],
    parameters: { method: 'DELETE', url: expr("{{ 'http://espocrm/api/v1' + \"/Lead/\" + ($(\"Create Synthetic Lead\").first().json.body?.id ?? $(\"Create Synthetic Lead\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"statusCode":403}],
});

const taskCreate = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Create Synthetic Task", position: [1880, 0],
    parameters: { method: 'POST', url: expr("{{ 'http://espocrm/api/v1/Task' }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', sendBody: true, contentType: 'json', specifyBody: 'json', jsonBody: expr("{{ JSON.stringify({ name: \"NEXUS OPS P5B2 Task \" + $(\"Seed Synthetic CRM Test\").first().json.run_id, status: \"Not Started\", description: \"Manual Phase 5B.2 connectivity verification\", assignedUserId: $(\"Get Current API User\").first().json.body?.user?.id ?? $(\"Get Current API User\").first().json.id }) }}"), options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"task-sample"},"statusCode":200}],
});

const taskRead = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Read Own Task", position: [2100, 0],
    parameters: { method: 'GET', url: expr("{{ 'http://espocrm/api/v1' + \"/Task/\" + ($(\"Create Synthetic Task\").first().json.body?.id ?? $(\"Create Synthetic Task\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"task-sample"},"statusCode":200}],
});

const taskUpdate = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Update Own Task", position: [2320, 0],
    parameters: { method: 'PUT', url: expr("{{ 'http://espocrm/api/v1' + \"/Task/\" + ($(\"Create Synthetic Task\").first().json.body?.id ?? $(\"Create Synthetic Task\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', sendBody: true, contentType: 'json', specifyBody: 'json', jsonBody: expr("{{ JSON.stringify({ description: \"Updated by NEXUS OPS P5B2 verification\" }) }}"), options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"id":"task-sample"},"statusCode":200}],
});

const taskDelete = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Attempt Task Delete", position: [2540, 0],
    parameters: { method: 'DELETE', url: expr("{{ 'http://espocrm/api/v1' + \"/Task/\" + ($(\"Create Synthetic Task\").first().json.body?.id ?? $(\"Create Synthetic Task\").first().json.id) }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"statusCode":403}],
});

const userAdmin = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Attempt User Administration Read", position: [2760, 0],
    parameters: { method: 'GET', url: expr("{{ 'http://espocrm/api/v1/User' }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"statusCode":403}],
});

const administration = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Attempt Administration Read", position: [2980, 0],
    parameters: { method: 'GET', url: expr("{{ 'http://espocrm/api/v1/Role' }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"statusCode":403}],
});

const unauthorizedEntity = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Attempt Unauthorized Email Read", position: [3200, 0],
    parameters: { method: 'GET', url: expr("{{ 'http://espocrm/api/v1/Email' }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"statusCode":403}],
});

const otherUserProbe = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: "Probe Existing Account Ownership", position: [3420, 0],
    parameters: { method: 'GET', url: expr("{{ 'http://espocrm/api/v1/Account?maxSize=1' }}"), authentication: 'genericCredentialType', genericAuthType: 'httpHeaderAuth', options: { response: { response: { fullResponse: true, neverError: true, responseFormat: 'json' } }, timeout: 30000 } },
    credentials: { httpHeaderAuth: newCredential('NEXUS OPS EspoCRM API') },
    onError: 'continueRegularOutput',
  },
  output: [{"body":{"total":0,"list":[]},"statusCode":200}],
});

const report = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Summarize CRM Permission Results', position: [3900, 0],
    parameters: { mode: 'runOnceForAllItems', language: 'javaScript', jsCode: "const seed = $('Seed Synthetic CRM Test').first().json || {};\nconst names = ['Create Synthetic Account', 'Read Own Account', 'Update Own Account', 'Attempt Account Delete', 'Create Synthetic Contact', 'Read Own Contact', 'Update Own Contact', 'Attempt Contact Delete', 'Create Synthetic Lead', 'Read Own Lead', 'Update Own Lead', 'Attempt Lead Delete', 'Create Synthetic Task', 'Read Own Task', 'Update Own Task', 'Attempt Task Delete', 'Attempt User Administration Read', 'Attempt Administration Read', 'Attempt Unauthorized Email Read', 'Probe Existing Account Ownership', 'Create Other-Owner Probe Account', 'Read Other-Owner Probe Account'];\nconst results = {};\nfor (const name of names) {\n  const item = $(name).first().json || {};\n  results[name] = { node: name, statusCode: item.statusCode ?? null, bodyId: item.body?.id ?? null, error: item.error?.message ?? null };\n}\nreturn [{ json: { schema_version: '5B.2', run_id: seed.run_id, created_at: seed.created_at, authentication: 'NEXUS OPS EspoCRM API', base_url: 'http://espocrm/api/v1', results, no_secret_output: true, no_external_action: true } }];" },
  },
  output: [{ schema_version: '5B.2', run_id: 'p5b2-sample', results: {}, no_secret_output: true, no_external_action: true }],
});

export default workflow('phase-5b-2-espocrm-connectivity-verification', 'NEXUS OPS | EspoCRM Connectivity Verification')
  .add(manual)
  .to(seed)
  .to(currentUser)
  .to(otherOwnerCreate)
  .to(otherOwnerRead)
  .to(accountCreate)
  .to(accountRead)
  .to(accountUpdate)
  .to(accountDelete)
  .to(contactCreate)
  .to(contactRead)
  .to(contactUpdate)
  .to(contactDelete)
  .to(leadCreate)
  .to(leadRead)
  .to(leadUpdate)
  .to(leadDelete)
  .to(taskCreate)
  .to(taskRead)
  .to(taskUpdate)
  .to(taskDelete)
  .to(userAdmin)
  .to(administration)
  .to(unauthorizedEntity)
  .to(otherUserProbe)
  .to(report)
  .group('Harness', [seed, currentUser], { description: 'Creates a run marker and resolves the authenticated API user.' })
  .group('Other-owner boundary', [otherOwnerCreate, otherOwnerRead], { description: 'Creates a record assigned to the system user and probes access without administrator credentials.' })
  .group('Account permissions', [accountCreate, accountRead, accountUpdate, accountDelete], { description: 'Creates, reads, updates and attempts to delete one explicitly assigned synthetic Account.' })
  .group('Contact permissions', [contactCreate, contactRead, contactUpdate, contactDelete], { description: 'Creates, reads, updates and attempts to delete one synthetic Contact.' })
  .group('Lead permissions', [leadCreate, leadRead, leadUpdate, leadDelete], { description: 'Creates, reads, updates and attempts to delete one explicitly assigned synthetic Lead.' })
  .group('Task permissions', [taskCreate, taskRead, taskUpdate, taskDelete], { description: 'Creates, reads, updates and attempts to delete one explicitly assigned synthetic Task.' })
  .group('Security boundaries', [userAdmin, administration, unauthorizedEntity, otherUserProbe], { description: 'Probes administrative, unauthorized-entity and other-owner access without escalation.' })
  .group('Verification report', [report], { description: 'Returns sanitized status codes and record identifiers without credential material.' });

