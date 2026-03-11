import { NextResponse } from "next/server";
import { getAllTodos, createTodo } from "@/lib/todos";

export async function GET() {
  const todos = getAllTodos();
  return NextResponse.json(todos);
}

export async function POST(request: Request) {
  const body: unknown = await request.json();

  if (
    typeof body !== "object" ||
    body === null ||
    !("title" in body) ||
    typeof (body as { title: unknown }).title !== "string" ||
    (body as { title: string }).title.trim() === ""
  ) {
    return NextResponse.json(
      { error: "Title is required and must be a non-empty string" },
      { status: 400 }
    );
  }

  const todo = createTodo((body as { title: string }).title.trim());
  return NextResponse.json(todo, { status: 201 });
}
