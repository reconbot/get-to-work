/** Downloads an MTA file and returns its bytes untouched: the MTA terms forbid modifying the data. */
export async function download(url: string, isValid: (body: Uint8Array) => boolean): Promise<Uint8Array> {
  const response = await fetch(url, { signal: AbortSignal.timeout(15_000) });
  if (!response.ok) throw new Error(`${url} answered ${response.status}`);
  const body = new Uint8Array(await response.arrayBuffer());
  // An error page served with a 200 must not replace the last good copy.
  if (!isValid(body)) throw new Error(`${url} answered ${body.length} bytes that aren't the expected file`);
  return body;
}

/** A GTFS-Realtime FeedMessage starts with its required header: field 1, length-delimited. */
export const isRealtime = (body: Uint8Array): boolean => body.length > 2 && body[0] === 0x0a;

export const isZip = (body: Uint8Array): boolean =>
  body.length > 4 && body[0] === 0x50 && body[1] === 0x4b && body[2] === 0x03 && body[3] === 0x04;
