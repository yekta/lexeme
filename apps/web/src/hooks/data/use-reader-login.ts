import { createReaderLoginResponse, okResponse, readerLoginResponse } from "@lexeme/contracts";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";

import { apiDelete, apiGet, apiPost } from "@/lib/api";

const READER_LOGIN_KEY = ["reader-login"];

export function useReaderLogin() {
  return useQuery({
    queryKey: READER_LOGIN_KEY,
    queryFn: () => apiGet("/api/reader-login", readerLoginResponse),
  });
}

export function useCreateReaderLogin() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: () => apiPost("/api/reader-login", createReaderLoginResponse, {}),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: READER_LOGIN_KEY }),
  });
}

export function useDeleteReaderLogin() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: () => apiDelete("/api/reader-login", okResponse),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: READER_LOGIN_KEY }),
  });
}
