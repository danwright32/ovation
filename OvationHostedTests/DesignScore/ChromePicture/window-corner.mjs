export function windowCorner(read, whose = "the window") {
  const pixels = typeof read === "string" && /^(\d+)(?:\.0+)?px$/.exec(read);
  if (!pixels) {
    throw new Error(`${whose}'s corner radius reads ${JSON.stringify(read)}, not a whole number of pixels a picture can name`);
  }
  return Number(pixels[1]);
}
