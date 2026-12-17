export const studentPasswordMinimum = 15;
export const studentPasswordMaximumBytes = 72;

const encoder = new TextEncoder();

export function validStudentPassword(password: string) {
  return password.length <= studentPasswordMaximumBytes
    && password.isWellFormed()
    && Array.from(password).length >= studentPasswordMinimum
    && encoder.encode(password).length <= studentPasswordMaximumBytes;
}
