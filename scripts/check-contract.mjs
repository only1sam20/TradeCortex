import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { parseDocument } from 'yaml';

const contractPath = process.argv[2] ?? new URL('../docs/TradeCortex_OpenAPI_v1.0.yaml', import.meta.url);
const expectedTagCounts = {
  'Public academy': 10,
  Identity: 11,
  'Student Portal': 7,
  Contributors: 6,
  'Admissions admin': 11,
  'Teaching admin': 6,
  'Publishing admin': 5,
  'Reviews admin': 7,
};
const securityByActor = {
  Public: [],
  'Public or signed in': [{}, { SessionCookie: [] }],
  'Verified session': [{ SessionCookie: [] }],
  'Eligible student': [{ SessionCookie: [] }],
  'Founder admin and AAL2': [{ SessionCookie: [] }],
  'Scoped setup': [{ SetupCookie: [] }, { SetupCookie: [], SessionCookie: [] }],
  'Scoped recovery': [{ RecoveryCookie: [] }],
  'Scoped reviewer': [{ ReviewCookie: [] }],
};
const expectedCookieNames = {
  SessionCookie: 'tc_session',
  SetupCookie: '__Secure-tc-setup',
  ReviewCookie: '__Secure-tc-review',
  RecoveryCookie: '__Secure-tc-recovery',
};
const methods = ['get', 'put', 'post', 'delete', 'options', 'head', 'patch', 'trace'];
const readMethods = ['get', 'head', 'options', 'trace'];
const jsonMediaType = 'application/json';
const problemMediaType = 'application/problem+json';

const document = parseDocument(await readFile(contractPath, 'utf8'));
assert.equal(document.errors.length, 0, document.errors.map((error) => error.message).join('\n'));
const contract = document.toJS({ maxAliasCount: 0 });

function resolveReference(reference) {
  assert.match(reference, /^#\//, `Only local references are supported: ${reference}`);
  let value = contract;
  for (const escapedPart of decodeURIComponent(reference.slice(2)).split('/')) {
    const part = escapedPart.replaceAll('~1', '/').replaceAll('~0', '~');
    assert.ok(value && Object.hasOwn(value, part), `Reference does not resolve: ${reference}`);
    value = value[part];
  }
  return value;
}

function checkReferences(value) {
  if (value === null || typeof value !== 'object') return;
  if (Object.hasOwn(value, '$ref')) resolveReference(value.$ref);
  for (const child of Object.values(value)) checkReferences(child);
}

function checkResponses(responses, location) {
  assert.ok(responses && Object.keys(responses).some((code) => /^[23]\d{2}$/.test(code)), `${location} needs a successful response`);
  for (const [code, definition] of Object.entries(responses)) {
    const label = `${location} response ${code}`;
    const response = definition.$ref ? resolveReference(definition.$ref) : definition;
    const headers = response.headers;
    assert.ok(response.description, `${label} needs a description`);
    assert.equal(headers?.['Cache-Control']?.schema?.const, 'no-store', `${label} must declare Cache-Control: no-store`);
    assert.equal(headers?.['X-Request-Id']?.schema?.format, 'uuid', `${label} must declare a UUID X-Request-Id`);

    if (/^[45]\d{2}$/.test(code)) {
      assert.equal(response.content?.[problemMediaType]?.schema?.$ref, '#/components/schemas/Problem', `${label} must use the Problem schema`);
    }
    if (code === '204') {
      assert.equal(response.content, undefined, `${label} cannot have a response body`);
    }
    if (code === '302' || code === '303') {
      assert.equal(response.content, undefined, `${label} must hand off through Location`);
      assert.equal(headers.Location?.schema?.pattern, '^https://t\\.me/', `${label} must describe a Telegram HTTPS location`);
      assert.equal(headers['Referrer-Policy']?.schema?.const, 'no-referrer', `${label} must suppress the referrer`);
    }
  }
}

function checkOperation(path, method, operation, pathItem) {
  const location = `${method.toUpperCase()} ${path}`;
  assert.match(operation.operationId ?? '', /^[a-z][A-Za-z0-9]+$/, `${location} needs an operation ID`);
  assert.equal(operation.tags?.length, 1, `${location} needs one approved tag`);
  assert.equal(operation.servers, undefined, `${location} must use the same-origin API base`);

  const actor = operation['x-actor'];
  assert.ok(Object.hasOwn(securityByActor, actor), `${location} needs an approved actor`);
  assert.deepEqual(operation.security, securityByActor[actor], `${location} has incorrect cookie security for ${actor}`);
  if (path.startsWith('/admin/')) {
    assert.equal(actor, 'Founder admin and AAL2', `${location} must require the founder role`);
    assert.equal(operation['x-required-assurance'], 'aal2', `${location} must require AAL2`);
  }
  if (!readMethods.includes(method)) {
    assert.equal(operation['x-same-origin-required'], true, `${location} must enforce the same origin`);
  }

  const parameters = [...(pathItem.parameters ?? []), ...(operation.parameters ?? [])].map((parameter) => (
    parameter.$ref ? resolveReference(parameter.$ref) : parameter
  ));
  const pathParameters = parameters.filter((parameter) => parameter.in === 'path');
  const placeholders = Array.from(path.matchAll(/\{([^{}]+)\}/g), ([, name]) => name);
  assert.deepEqual(pathParameters.map((parameter) => parameter.name).sort(), placeholders.sort(), `${location} has mismatched path parameters`);
  for (const parameter of pathParameters) {
    assert.equal(parameter.required, true, `${location} must require ${parameter.name}`);
    assert.ok(parameter.schema, `${location} must describe the schema for ${parameter.name}`);
  }
  if (parameters.some((parameter) => parameter.name === 'If-Match' && parameter.in === 'header')) {
    assert.ok(operation.responses?.['412'] && operation.responses?.['428'], `${location} must document stale and missing preconditions`);
  }

  if (operation.requestBody) {
    assert.equal(operation.requestBody.required, true, `${location} must require its JSON body`);
    assert.ok(operation.requestBody.content?.[jsonMediaType]?.schema, `${location} needs a JSON request schema`);
  }
  checkResponses(operation.responses, location);
}

assert.equal(contract.openapi, '3.1.1');
assert.equal(contract.info?.version, '1.0.0');
assert.deepEqual(contract.servers?.map((server) => server.url), ['/api/v1']);
for (const [scheme, cookieName] of Object.entries(expectedCookieNames)) {
  const securityScheme = contract.components?.securitySchemes?.[scheme];
  assert.deepEqual([securityScheme?.type, securityScheme?.in, securityScheme?.name], ['apiKey', 'cookie', cookieName]);
}
checkReferences(contract);

const paths = Object.entries(contract.paths);
const operationIds = new Set();
const tagCounts = {};
for (const [path, pathItem] of paths) {
  assert.ok(path.startsWith('/') && !path.startsWith('/api/v1/'), `Invalid relative API path: ${path}`);
  assert.equal(pathItem.servers, undefined, `${path} must use the same-origin API base`);
  for (const method of methods) {
    const operation = pathItem[method];
    if (!operation) continue;
    checkOperation(path, method, operation, pathItem);
    assert.ok(!operationIds.has(operation.operationId), `Duplicate operation ID: ${operation.operationId}`);
    operationIds.add(operation.operationId);
    const [tag] = operation.tags;
    assert.ok(Object.hasOwn(expectedTagCounts, tag), `Unknown operation tag: ${tag}`);
    tagCounts[tag] = (tagCounts[tag] ?? 0) + 1;
  }
}
assert.equal(paths.length, 53, 'The approved baseline has 53 API paths');
assert.equal(operationIds.size, 63, 'The approved baseline has 63 API operations');
assert.deepEqual(tagCounts, expectedTagCounts);

console.log(`TradeCortex OpenAPI ${contract.openapi} baseline passed (${paths.length} paths, ${operationIds.size} operations).`);
