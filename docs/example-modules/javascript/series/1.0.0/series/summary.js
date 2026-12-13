export function summarize(values) {
  if (values.length === 0) throw Error("No values");
  const sum = values.reduce((total, value) => total + value, 0);
  return { count: values.length, mean: sum / values.length };
}
