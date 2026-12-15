import english from "./en.json";

const messages: Record<string, string> = english;
export function englishText(value: string | null | undefined) {
  return value ? messages[value.trim().replace(/\s+/g, " ")] ?? value : value;
}

export function englishError(value: string) {
  // 서버 오류만 번역하며 게시글·댓글·사용자 입력에는 적용하지 않습니다.
  return messages[value.trim().replace(/\s+/g, " ")] ?? (/[가-힣]/.test(value)
    ? "We could not complete your request. Check your input and connection, then try again."
    : value);
}

export function englishLink(value: string) {
  return value === "/feedback" ? "/en/feedback/" : value;
}
