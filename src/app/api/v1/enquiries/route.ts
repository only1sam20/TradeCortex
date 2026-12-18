import { apiHandler, isSameOrigin, readJson } from "@/lib/server/api";
import { authConfig } from "@/lib/server/config";
import { enquiryForm, recordEnquiry } from "@/lib/server/enquiries";

const messages = {
  name: "Enter your name (up to 120 characters).",
  email: "Enter a valid email address (up to 254 characters).",
  message: "Enter your question (up to 2,000 characters).",
};

export const POST = apiHandler(async (response, request: Request) => {
  const config = authConfig();
  if (!config) return response.problem("TEMPORARILY_UNAVAILABLE");
  if (!isSameOrigin(request, config.appOrigin)) return response.problem("ACCESS_DENIED");

  const input = await readJson(request, enquiryForm, 32_768);
  if (input.problem) {
    const fields = [...new Set(input.issues?.map((issue) => issue.path[0]))];
    const invalidFields = (Object.keys(messages) as (keyof typeof messages)[])
      .filter((field) => fields.includes(field)).map((field) => ({ field, message: messages[field] }));
    return response.problem(input.problem, { invalidFields });
  }

  const result = await recordEnquiry(request, input.data);
  if (result.problem) return response.problem(result.problem, "retryAfter" in result ? { retryAfter: result.retryAfter } : undefined);
  return response.json(result.data, 201);
});
