const fib = (n) => (n < 2 ? n : fib(n - 1) + fib(n - 2));
export const run = () => fib(40);
