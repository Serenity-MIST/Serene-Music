// Minimal JSON Schema (2020-12 subset) validator, so the runner needs no
// npm packages. Supports what the Serene schemas use: type, const, enum,
// required, properties, additionalProperties:false, items, minItems,
// uniqueItems, minLength, maxLength, pattern, minimum, maximum,
// exclusiveMinimum, $ref to #/$defs/*.

function typeOf(v) {
  if (v === null) return "null";
  if (Array.isArray(v)) return "array";
  if (Number.isInteger(v)) return "integer";
  return typeof v;
}

function typeMatches(v, t) {
  const actual = typeOf(v);
  if (t === "number") return actual === "number" || actual === "integer";
  return actual === t;
}

export function validate(schema, value, root = schema, path = "$", errors = []) {
  if (schema.$ref) {
    const name = schema.$ref.replace(/^#\/\$defs\//, "");
    return validate(root.$defs[name], value, root, path, errors);
  }
  if (schema.type) {
    const types = Array.isArray(schema.type) ? schema.type : [schema.type];
    if (!types.some((t) => typeMatches(value, t))) {
      errors.push(`${path}: expected ${types.join("|")}, got ${typeOf(value)}`);
      return errors;
    }
  }
  if ("const" in schema && value !== schema.const) errors.push(`${path}: must be ${JSON.stringify(schema.const)}`);
  if (schema.enum && !schema.enum.includes(value)) errors.push(`${path}: ${JSON.stringify(value)} not one of ${schema.enum.join(", ")}`);
  if (typeof value === "string") {
    if (schema.minLength != null && value.length < schema.minLength) errors.push(`${path}: shorter than ${schema.minLength}`);
    if (schema.maxLength != null && value.length > schema.maxLength) errors.push(`${path}: longer than ${schema.maxLength}`);
    if (schema.pattern && !new RegExp(schema.pattern, "u").test(value)) errors.push(`${path}: does not match ${schema.pattern}`);
  }
  if (typeof value === "number") {
    if (schema.minimum != null && value < schema.minimum) errors.push(`${path}: below ${schema.minimum}`);
    if (schema.maximum != null && value > schema.maximum) errors.push(`${path}: above ${schema.maximum}`);
    if (schema.exclusiveMinimum != null && value <= schema.exclusiveMinimum) errors.push(`${path}: must be > ${schema.exclusiveMinimum}`);
  }
  if (Array.isArray(value)) {
    if (schema.minItems != null && value.length < schema.minItems) errors.push(`${path}: needs at least ${schema.minItems} items`);
    if (schema.uniqueItems && new Set(value.map((v) => JSON.stringify(v))).size !== value.length) errors.push(`${path}: items must be unique`);
    if (schema.items) value.forEach((v, i) => validate(schema.items, v, root, `${path}[${i}]`, errors));
  }
  if (typeOf(value) === "object") {
    for (const r of schema.required ?? []) if (!(r in value)) errors.push(`${path}: missing "${r}"`);
    for (const [k, v] of Object.entries(value)) {
      if (schema.properties?.[k]) validate(schema.properties[k], v, root, `${path}.${k}`, errors);
      else if (schema.additionalProperties === false) errors.push(`${path}: unknown property "${k}"`);
    }
  }
  return errors;
}

/** Rules the schema can't express. */
export function manifestRules(m) {
  const errors = [];
  const has = (f) => m.provides?.includes(f);
  if (m.kinds?.includes("source") && !(has("search") && has("resolveStream")))
    errors.push("a source must provide search and resolveStream");
  if (m.kinds?.includes("importer")) {
    if (!has("importPlaylist")) errors.push("an importer must provide importPlaylist");
    if (!m.importUrlPatterns?.length) errors.push("an importer must list importUrlPatterns");
  }
  if (has("importPlaylist") && !m.kinds?.includes("importer")) errors.push("importPlaylist needs kind importer");
  if (has("resolveStream") && !m.kinds?.includes("source")) errors.push("resolveStream needs kind source");
  for (const p of m.importUrlPatterns ?? []) {
    try {
      new RegExp(p);
    } catch (e) {
      errors.push(`bad importUrlPattern ${p}: ${e.message}`);
    }
  }
  for (const s of m.settings ?? []) if (s.type === "select" && !s.options?.length) errors.push(`setting ${s.key}: select needs options`);
  return errors;
}
